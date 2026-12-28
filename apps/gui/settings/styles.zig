//! Settings › Styles (Mnemopyx, 2026-12-15): the project's styles made and
//! managed in one place, in Settings' Project scope (stored with the
//! file). Choosing a style for something stays a value in its Properties;
//! here styles are listed by kind, made, copied, renamed and edited.
//!
//! Kinds: text styles, paragraph styles, pens (stroke styles) and fills.
//! Each kind's editor is the one Properties already used, so a style edits
//! the same wherever it is reached. Each style shows what uses it; Delete
//! moves those users onto the document's default style of its kind
//! (Mnemopyx, 2026-12-15).

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const refId = layout.model.refId;
const optId = layout.model.optId;
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const i18n = @import("../i18n.zig");
const controls = @import("controls.zig");
const ext_manager = @import("ext_manager.zig");
const style_props = @import("../style_props.zig");
const sketch_properties = @import("../sketch/properties.zig");
const sketch_ink = @import("../sketch/ink.zig");

pub const Kind = enum(u8) {
    text,
    paragraph,
    pen,
    fill,

    pub fn label(k: Kind) []const u8 {
        return switch (k) {
            .text => "Text",
            .paragraph => "Paragraph",
            .pen => "Pens",
            .fill => "Fills",
        };
    }

    fn about(k: Kind) []const u8 {
        return switch (k) {
            .text => "Faces, size and rules for text: what tracks, captions and cells are set in.",
            .paragraph => "Alignment, indents and spacing that paragraphs of flows take.",
            .pen => "What inked line art is drawn with: width, color, caps, joins and dashes.",
            .fill => "What sketch areas are filled with: solid, hatch or image, and what a fill means when made.",
        };
    }
};

const kinds = std.enums.values(Kind);

/// The kind shown, and the style chosen in each kind's list (an index).
/// Which one is looked at here, not a state of the document.
pub var kind: Kind = .text;
pub var chosen: [kinds.len]usize = @splat(0);

fn count(k: Kind) usize {
    const m = &doc.state.model;
    return switch (k) {
        .text => m.styles.items.len,
        .paragraph => m.paragraph_styles.items.len,
        .pen => m.stroke_styles.items.len,
        .fill => m.fill_styles.items.len,
    };
}

fn nameOf(k: Kind, i: usize) []const u8 {
    const m = &doc.state.model;
    return switch (k) {
        .text => doc.state.model.nameOf(m.styles.items[i]),
        .paragraph => doc.state.model.nameOf(m.paragraph_styles.items[i]),
        .pen => doc.state.model.nameOf(m.stroke_styles.items[i]),
        .fill => doc.state.model.nameOf(m.fill_styles.items[i]),
    };
}

/// The section: the scope it is stored in, the kinds as tabs, then the
/// kind's styles beside the chosen one's settings.
pub fn styles() void {
    {
        var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .h = 10 } });
        defer bar.deinit();
        ext_manager.chip("Project · stored with the file", true, 1);
    }
    if (!doc.part_open) {
        controls.para("Open or start a project to see its styles.", 2, true);
        return;
    }
    kindTabs();
    controls.para(kind.about(), 3, true);
    const n = count(kind);
    const ki = @backingInt(kind);
    if (chosen[ki] >= n and n > 0) chosen[ki] = n - 1;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    {
        var left = dvui.box(@src(), .{ .dir = .vertical }, .{ .min_size_content = .{ .w = 230 }, .max_size_content = .width(230), .margin = .{ .w = 20 } });
        defer left.deinit();
        {
            var list = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .border = .all(1), .color_border = .{ .color = app.colors.hairline }, .corners = .all(3), .background = true, .color_fill = .{ .color = app.colors.surface } });
            defer list.deinit();
            if (n == 0) controls.para("None yet.", 4, true);
            for (0..n) |i| styleRow(i, n);
        }
        {
            var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
            defer bar.deinit();
            ext_manager.iconButton(@src(), "settings.styles.new", .plus_circle, @backingInt(kind), .{ .gravity_y = 0.5 });
            if (n > 0) ext_manager.iconButton(@src(), "settings.styles.duplicate", .stack, @backingInt(kind), .{ .gravity_y = 0.5, .margin = .{ .x = 6 } });
        }
    }
    {
        var right = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        defer right.deinit();
        if (n > 0) editor(kind, chosen[ki]) else controls.para("Make one with New: it starts from Graven's defaults.", 5, true);
    }
}

/// The kinds, a row of tabs: the shown one tinted, an accent bar under it.
fn kindTabs() void {
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .h = 8 }, .border = .{ .h = 1 }, .color_border = .{ .color = app.colors.hairline } });
    defer bar.deinit();
    for (kinds, 0..) |k, i| {
        const tag = app.uniqueTag("settings.styles.kind");
        const on = k == kind;
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{
            .id_extra = i,
            .tag = tag,
            .label = .{ .text = k.label() },
            .margin = .{ .w = 2 },
            .padding = .{ .x = 14, .y = 6, .w = 14, .h = 7 },
            .corners = .all(0),
            .border = .all(0),
            .background = true,
            .color_fill = .{ .color = if (on) app.colors.accent_tint else app.colors.surface.opacity(0) },
            .color_fill_hover = .{ .color = if (on) app.colors.accent_tint else app.colors.chrome_ink.opacity(0.06) },
            .color_fill_press = .{ .color = app.colors.chrome_ink.opacity(0.12) },
        });
        bw.processEvents();
        bw.drawBackground();
        var cb: [48]u8 = undefined;
        const text = std.fmt.bufPrint(&cb, "{s}  {d}", .{ i18n.text(k.label()), count(k) }) catch k.label();
        dvui.labelNoFmt(@src(), text, .{}, .{ .padding = .all(0), .font = if (on) words.font(.strong) else dvui.Font.theme(.body), .color_text = .{ .color = app.colors.chrome_ink } });
        if (on) {
            const r = bw.data().borderRectScale().r;
            const sc = dvui.windowNaturalScale();
            (dvui.Rect.Physical{ .x = r.x, .y = r.y + r.h - 3 * sc, .w = r.w, .h = 3 * sc }).fill(.all(0), .{ .color = .{ .color = app.colors.accent } });
        }
        if (bw.clicked()) app.pushButtonEvent(tag, @intCast(i));
        bw.drawFocus();
        bw.deinit();
        app.recordDrawn(tag, @intCast(i));
    }
}

/// A style in the list: its name; a click shows its settings.
fn styleRow(i: usize, n: usize) void {
    const tag = app.uniqueTag("settings.styles.style");
    const on = i == chosen[@backingInt(kind)];
    const name = nameOf(kind, i);
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{
        .id_extra = i,
        .expand = .horizontal,
        .tag = tag,
        .label = .{ .text = name },
        .margin = .all(0),
        .padding = .{ .x = 10, .y = 6, .w = 10, .h = 6 },
        .corners = .all(0),
        .border = .{ .h = if (i + 1 < n) 1 else 0 },
        .color_border = .{ .color = app.colors.hairline.opacity(0.6) },
        .background = true,
        .color_fill = .{ .color = if (on) app.colors.accent_tint else app.colors.surface },
        .color_fill_hover = .{ .color = if (on) app.colors.accent_tint else app.colors.chrome_ink.opacity(0.05) },
        .color_fill_press = .{ .color = app.colors.chrome_ink.opacity(0.1) },
    });
    bw.processEvents();
    bw.drawBackground();
    dvui.labelNoFmt(@src(), name, .{}, .{ .padding = .all(0), .font = if (on) words.font(.strong) else dvui.Font.theme(.body) });
    if (bw.clicked()) app.pushButtonEvent(tag, @intCast(i));
    bw.drawFocus();
    bw.deinit();
    app.recordDrawn(tag, @intCast(i));
}

/// Style `i` of kind `k`: its name, then its settings, edited as
/// Properties edits them.
fn editor(k: Kind, i: usize) void {
    const saved_group = app.pushGroup("settings.styles");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    dvui.labelNoFmt(@src(), nameOf(k, i), .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .h = 6 } });
    usedBy(k, i);
    switch (k) {
        .text => style_props.styleProperties(m.styles.items[i].id) catch {},
        .paragraph => {
            var ps = m.paragraph_styles.items[i].*;
            if (app.textProp("Name", doc.state.model.nameOf(ps), 1)) |name| {
                _ = app.actM(app.mergeKey(.{ "paragraph style name", ps.id }), .renameObject, .{ ps.id, name }) catch {};
                return;
            }
            _ = app.pushGroup("flow-style");
            if (style_props.paragraphFields(&ps, 0, null)) _ = app.act(.setParagraphStyle, .{ ps.id, ps }) catch {
                app.tell("Those paragraph settings could not be used. ");
            };
        },
        .pen => {
            const st = m.stroke_styles.items[i].*;
            if (app.textProp("Name", m.nameOf(st), 1)) |name| {
                _ = app.actM(app.mergeKey(.{ "pen name", st.id }), .setStrokeStyle, .{ st.id, name, st.stroke }) catch {};
                return;
            }
            _ = app.pushGroup("ink");
            sketch_properties.strokeStyleFields(i);
        },
        .fill => {
            const st = m.fill_styles.items[i].*;
            if (app.textProp("Name", m.nameOf(st), 1)) |name| {
                _ = app.actM(app.mergeKey(.{ "fill name", st.id }), .renameObject, .{ st.id, name }) catch {};
                return;
            }
            _ = app.pushGroup("fill");
            sketch_properties.fillStyleFields(i);
        },
    }
}

/// A new style of kind `k`, chosen: from Graven's defaults (a pen or fill
/// from the current one, as the sketch's New does).
pub fn newStyle(k: Kind) void {
    const m = &doc.state.model;
    var buf: [48]u8 = undefined;
    switch (k) {
        .text => {
            const name = m.freshName(&buf, .styles, "Style");
            _ = app.act(.addStyle, .{ name, layout.model.StyleSize{ .cap_height = 3 } }) catch return;
        },
        .paragraph => {
            const ps: layout.model.ParagraphStyle = .{};
            _ = app.act(.addParagraphStyle, .{ m.nextParagraphStyleName(&buf), ps }) catch return;
        },
        .pen => sketch_ink.newStrokeStyle(),
        .fill => sketch_ink.newFillStyle(),
    }
    kind = k;
    chosen[@backingInt(k)] = count(k) -| 1;
}

/// A copy of the chosen style of kind `k`, chosen.
pub fn duplicate(k: Kind) void {
    const m = &doc.state.model;
    const i = chosen[@backingInt(k)];
    if (i >= count(k)) return;
    var buf: [160]u8 = undefined;
    const name = copyName(&buf, k, nameOf(k, i));
    switch (k) {
        .text => _ = app.act(.copyStyle, .{ m.styles.items[i].id, name }) catch return,
        .paragraph => _ = app.act(.copyParagraphStyle, .{ m.paragraph_styles.items[i].id, name }) catch return,
        .pen => _ = app.act(.copyStrokeStyle, .{ m.stroke_styles.items[i].id, name }) catch return,
        .fill => {
            _ = app.act(.addFillStyle, .{ name, m.fill_styles.items[i].* }) catch return;
        },
    }
    chosen[@backingInt(k)] = count(k) -| 1;
}

/// What a copy of the style named `of` is called: "Pen copy", then "Pen
/// copy 2" and on, the first no other style of kind `k` has.
fn copyName(buf: []u8, k: Kind, of: []const u8) []const u8 {
    const m = &doc.state.model;
    const c: layout.model.Model.Container = switch (k) {
        .text => .styles,
        .paragraph => .paragraph_styles,
        .pen => .stroke_styles,
        .fill => .fill_styles,
    };
    var name = std.fmt.bufPrint(buf, "{s} copy", .{of}) catch return "Copy";
    var n: usize = 2;
    while (m.nameTaken(c, name)) : (n += 1) name = std.fmt.bufPrint(buf, "{s} copy {d}", .{ of, n }) catch return "Copy";
    return name;
}

fn idOf(k: Kind, i: usize) layout.model.ObjectId {
    const m = &doc.state.model;
    return switch (k) {
        .text => m.styles.items[i].id,
        .paragraph => m.paragraph_styles.items[i].id,
        .pen => m.stroke_styles.items[i].id,
        .fill => m.fill_styles.items[i].id,
    };
}

/// The document's default style of kind `k` other than `id`, which its
/// users move to when `id` is deleted: the Default style template's text
/// or paragraph style, the pen or fill new ink takes; else the first other
/// style of the kind. Null when `id` is the only one.
pub fn defaultFor(k: Kind, id: layout.model.ObjectId) ?layout.model.ObjectId {
    const m = &doc.state.model;
    const preferred: ?layout.model.ObjectId = switch (k) {
        .text => if (m.templates.items.len > 0) refId(m.templates.items[0].text) else null,
        .paragraph => if (m.templates.items.len > 0) optId(m.templates.items[0].paragraph) else null,
        .pen => m.currentStroke(),
        .fill => m.currentFill(),
    };
    if (preferred) |p| if (p != id and p != .none and indexOf(k, p) != null) return p;
    for (0..count(k)) |j| if (idOf(k, j) != id) return idOf(k, j);
    return null;
}

fn indexOf(k: Kind, id: layout.model.ObjectId) ?usize {
    for (0..count(k)) |j| if (idOf(k, j) == id) return j;
    return null;
}

/// What uses style `i`: how many references and the named things they
/// are in; then Delete, which says where its users go.
fn usedBy(k: Kind, i: usize) void {
    const id = idOf(k, i);
    const u = doc.state.model.usesOfStyle(id);
    var buf: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    if (u.count == 0) {
        w.writeAll("Nothing uses it.") catch {};
    } else {
        w.print("Used {d} time{s}: ", .{ u.count, if (u.count == 1) "" else "s" }) catch {};
        for (u.hits[0..u.n_hits], 0..) |h, j| {
            if (j > 0) w.writeAll(", ") catch {};
            if (h.name.len > 0) w.print("{s} ({s})", .{ h.name, listName(h.list) }) catch {} else w.writeAll(listName(h.list)) catch {};
        }
        if (u.n_hits == u.hits.len) w.writeAll(" \u{2026}") catch {};
    }
    controls.para(w.buffered(), 40, true);
    const to = defaultFor(k, id) orelse {
        controls.note("The only one of its kind: it cannot be deleted.", 41);
        return;
    };
    {
        var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .h = 4 } });
        defer bar.deinit();
        ext_manager.iconButton(@src(), "settings.styles.delete", .trash, @intCast(i), .{ .gravity_y = 0.5, .id_extra = 1 });
        if (u.count > 0) {
            var nb: [200]u8 = undefined;
            const j = indexOf(k, to).?;
            const t = std.fmt.bufPrint(&nb, "its users move to {s}", .{nameOf(k, j)}) catch "its users move to the default";
            dvui.labelNoFmt(@src(), t, .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 10 }, .color_text = .{ .color = app.colors.chrome_muted } });
        }
    }
}

/// A model list's name as the interface says it. Every list that can hold
/// a style's user is here; one that is not is said plainly, not by its
/// field's name.
fn listName(list: []const u8) []const u8 {
    const pairs = .{
        .{ "connector_styles", "connector style" },
        .{ "tiles", "tile" },              .{ "articles", "article" },
        .{ "generators", "generated objects" }, .{ "cases", "case" },
        .{ "flow_placements", "placed text" }, .{ "plans", "plan" },
        .{ "blank_prototype", "blank tiles" }, .{ "bindings", "linked text" },
        .{ "styles", "text style" },       .{ "paragraph_styles", "paragraph style" },
        .{ "stroke_styles", "pen" },       .{ "fill_styles", "fill" },
        .{ "templates", "style template" }, .{ "flows", "flow" },
        .{ "spaces", "canvas" },           .{ "prototypes", "prototype" },
        .{ "sketches", "sketch" },         .{ "figures", "figure" },
        .{ "sheets", "sheet" },            .{ "current_fill", "new fills" },
        .{ "current_stroke", "new ink" },     .{ "panels", "panel" },
    };
    inline for (pairs) |pr| if (std.mem.eql(u8, list, pr[0])) return pr[1];
    return "another object";
}

/// Style `i` of kind `k` deleted, its users moved to the default; one
/// undo step.
pub fn delete(k: Kind, i: usize) void {
    if (i >= count(k)) return;
    const id = idOf(k, i);
    const to = defaultFor(k, id) orelse return;
    const gone = std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}", .{nameOf(k, i)}) catch "It";
    _ = app.act(.removeStyle, .{ id, to }) catch {
        app.tell("That style could not be deleted. ");
        return;
    };
    if (k == .text) if (doc.state.label_style) |ls| if (ls == id) {
        doc.state.label_style = to;
    };
    chosen[@backingInt(k)] = indexOf(k, to) orelse 0;
    app.sayFmt(.info, "Deleted {s}; what used it now uses {s}. ", .{ gone, nameOf(k, chosen[@backingInt(k)]) });
}

pub const handlers = [_]app.ButtonHandler{
    app.handler("styles.manage-styles", struct {
        fn f(_: i32) void {
            kind = .text;
            @import("view.zig").show(.styles, false);
        }
    }.f),
    app.handler("settings.styles.kind", struct {
        fn f(arg: i32) void {
            if (arg >= 0 and arg < kinds.len) kind = kinds[@intCast(arg)];
        }
    }.f),
    app.handler("settings.styles.style", struct {
        fn f(arg: i32) void {
            if (arg >= 0) chosen[@backingInt(kind)] = @intCast(arg);
        }
    }.f),
    app.handler("settings.styles.new", struct {
        fn f(arg: i32) void {
            if (arg >= 0 and arg < kinds.len) newStyle(kinds[@intCast(arg)]);
        }
    }.f),
    app.handler("settings.styles.delete", struct {
        fn f(arg: i32) void {
            if (arg >= 0) delete(kind, @intCast(arg));
        }
    }.f),
    app.handler("settings.styles.duplicate", struct {
        fn f(arg: i32) void {
            if (arg >= 0 and arg < kinds.len) duplicate(kinds[@intCast(arg)]);
        }
    }.f),
};
