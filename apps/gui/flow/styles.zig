const std = @import("std");
const title_bar = @import("../title_bar.zig");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const refId = layout.model.refId;
const optId = layout.model.optId;
const accepted = @import("../fields.zig");
const Parent = layout.model.Parent;
const app = @import("../main.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const writing = @import("../writing.zig");
const canvas_arrays = @import("../canvas/arrays.zig");

/// Gives the flow of text layout `ri` of panel `pi` the styles of
/// template `tid` (null: the Default), with no overrides, joined to the
/// step under way.
fn styleFlowFrom(pi: Parent, ri: usize, tid: ?layout.model.ObjectId) !void {
    const m = &doc.state.model;
    const fid = (m.trackFlow(pi, ri) orelse return).id;
    const id = tid orelse try style_props.defaultTemplate();
    const t = (m.styleTemplate(id) orelse return).*;
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, refId(t.text), optId(t.paragraph), @as(?layout.model.Leading, null), id });
}

/// A new text layout's flow: the styles of the template chosen in the
/// Add tracks tool's options (the Default when none is, or it is gone).
pub fn styleNewFlow(pi: Parent, ri: usize) !void {
    const tid = app.tracks_tool.template;
    try styleFlowFrom(pi, ri, if (doc.state.model.styleTemplate(tid) != null) tid else null);
}

/// The flow of track `ri` of panel `pi`, when it has a flow style.
pub fn flowStyled(pi: Parent, ri: usize) ?*const layout.model.Flow {
    const head = doc.state.model.threadHead(pi, ri);
    const fl = doc.state.model.trackFlow(head.parent, head.region) orelse return null;
    if (fl.style.obj() == null or doc.state.model.styleIndex(refId(fl.style)) == null) return null;
    return fl;
}

/// The template flow `fl` takes its styles from, if it has one.
fn flowTemplate(fl: *const layout.model.Flow) ?layout.model.StyleTemplate {
    return if (doc.state.model.styleTemplate(refId(fl.template))) |t| t.* else null;
}

/// What a flow overrides of its template.
const Overrides = struct {
    size: bool = false,
    paragraph: bool = false,
    leading: bool = false,

    fn any(o: Overrides) bool {
        return o.size or o.paragraph or o.leading;
    }
};

fn flowOverrides(fl: *const layout.model.Flow) Overrides {
    const m = &doc.state.model;
    const t = flowTemplate(fl) orelse return .{};
    const para = if (fl.paragraph_default.eql(t.paragraph)) false else if (layout.model.optId(fl.paragraph_default)) |own| (if (layout.model.optId(t.paragraph)) |tp| (if (m.paraStyle(own)) |a| (if (m.paraStyle(tp)) |b| !paraSame(a.*, b.*) else true) else false) else true) else true;
    return .{
        .size = !fl.style.eql(t.text) and t.text.obj() != null and @abs(style_props.styleEmMm(refId(fl.style)) - style_props.styleEmMm(refId(t.text))) > 1e-6,
        .paragraph = para,
        .leading = fl.leading != null,
    };
}

/// Whether two paragraph styles set the same (their names aside).
fn paraSame(a: layout.model.ParagraphStyle, b: layout.model.ParagraphStyle) bool {
    var x = a;
    const y = b;
    x.id = y.id;
    return std.meta.eql(x, y);
}

/// Flow `fid`'s own text style: made (based on its template's, joined to
/// the step under way) when it takes the template's.
fn flowOwnText(fid: layout.model.ObjectId) !layout.model.StyleId {
    const m = &doc.state.model;
    const fl = m.flows.items[m.flowIndex(fid) orelse return error.NoSuchObject];
    const t = flowTemplate(fl) orelse return refId(fl.style);
    if (!fl.style.eql(t.text)) return refId(fl.style);
    var nb: [128]u8 = undefined;
    const name = std.fmt.bufPrint(&nb, "{s} text", .{fl.name}) catch "Flow text";
    // One made for it before and since let go, else a new one.
    const own = blk: {
        for (m.styles.items) |st| if (st.base.eql(t.text) and std.mem.eql(u8, doc.state.model.nameOf(st), name)) break :blk st.id;
        break :blk try doc.hist.join(m, .deriveStyle, .{ refId(t.text), name });
    };
    const f2 = m.flows.items[m.flowIndex(fid).?];
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, own, optId(f2.paragraph_default), f2.leading, refId(f2.template) });
    return own;
}

/// Flow `fid`'s own paragraph style: a copy of its template's, made
/// (joined to the step under way) when it takes the template's.
fn flowOwnParagraph(fid: layout.model.ObjectId) !?layout.model.ParaId {
    const m = &doc.state.model;
    const fl = m.flows.items[m.flowIndex(fid) orelse return error.NoSuchObject];
    const t = flowTemplate(fl) orelse return optId(fl.paragraph_default);
    if (!fl.paragraph_default.eql(t.paragraph)) return optId(fl.paragraph_default);
    const src = layout.model.optId(t.paragraph) orelse return null;
    var nb: [128]u8 = undefined;
    const name = std.fmt.bufPrint(&nb, "{s} paragraph", .{fl.name}) catch "Flow paragraph";
    const own = blk: {
        for (m.paragraph_styles.items) |ps| if (std.mem.eql(u8, doc.state.model.nameOf(ps), name)) break :blk ps.id;
        break :blk try doc.hist.join(m, .copyParagraphStyle, .{ src, name });
    };
    const f2 = m.flows.items[m.flowIndex(fid).?];
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, refId(f2.style), @as(?layout.model.ParaId, own), f2.leading, refId(f2.template) });
    return own;
}

/// A style template: its name, its text size, its leading and its
/// paragraph settings, shared by every flow made from it (those that
/// override one keep their own).
pub fn templateProperties(id: layout.model.ObjectId) !void {
    const m = &doc.state.model;
    const t = (m.styleTemplate(id) orelse return).*;
    if (app.textProp("Name", doc.state.model.nameOf(t), 1)) |name| _ = try app.act(.renameStyleTemplate, .{ id, name });
    if (m.styleIndex(refId(t.text))) |si| app.propText("Text style", "{s}", .{doc.state.model.nameOf(m.styles.items[si])}, 2);
    if (m.styleIndex(refId(t.text)) != null) try styleSizeProps(refId(t.text), false);
    {
        if (leadingProp("Leading", t.leading, style_props.styleEmMm(refId(t.text)), 4)) |edit| switch (edit) {
            .auto => _ = try app.act(.setTemplateLeading, .{ id, @as(?layout.model.Leading, null) }),
            .quantity => |l| if ((l.resolve(style_props.styleEmMm(refId(t.text))) orelse 0) > 0.01) {
                _ = try app.act(.setTemplateLeading, .{ id, @as(?layout.model.Leading, l) });
            } else {
                app.tell("That leading is too small: baselines must be apart. ");
            },
        };
    }
    if (layout.model.optId(t.paragraph)) |pid| if (m.paraStyle(pid)) |p| {
        var ps = p.*;
        if (style_props.paragraphFields(&ps, 2000, null)) _ = try app.actM(app.mergeKey(.{ "paragraph style", pid }), .setParagraphStyle, .{ pid, ps });
    };
    var n: usize = 0;
    var own: usize = 0;
    for (m.flows.items) |f| {
        if (layout.model.refId(f.template) != id) continue;
        n += 1;
        if (flowOverrides(f).any()) own += 1;
    }
    app.propText("Flows made from it", "{d}", .{n}, 5);
    app.propText("Flows overriding it", "{d}", .{own}, 6);
}

/// The track the flow-style buttons act on: the context's, else the
/// flow cursor's.
fn flowStyleTrack() ?struct { Parent, usize } {
    return switch (doc.state.context) {
        .region => |r| .{ r.parent, r.region },
        else => if (writing.flow()) |c| .{ c.parent, c.region } else null,
    };
}

/// Drops the flow's overrides: it takes its template's styles again.
pub fn flowStyleClear() void {
    const tr = flowStyleTrack() orelse return;
    const fl = flowStyled(tr[0], tr[1]) orelse return;
    const t = flowTemplate(fl) orelse {
        app.tell("This flow has no template: Save as template makes one. ");
        return;
    };
    if (!flowOverrides(fl).any() and fl.style.eql(t.text) and fl.paragraph_default.eql(t.paragraph)) {
        app.tell("This flow overrides nothing of its template. ");
        return;
    }
    app.act(.setFlowStyle, .{ fl.id, refId(t.text), optId(t.paragraph), @as(?layout.model.Leading, null), t.id }) catch {
        app.tell("The overrides were not cleared. ");
        return;
    };
    app.tell("Overrides cleared: the flow takes its template's styles. ");
}

/// Puts the flow's overrides into its template (FrameMaker's Update All):
/// every flow made from it that does not override them follows.
pub fn flowStyleUpdateAll() void {
    const tr = flowStyleTrack() orelse return;
    const fl = flowStyled(tr[0], tr[1]) orelse return;
    const t = flowTemplate(fl) orelse {
        app.tell("This flow has no template: Save as template makes one. ");
        return;
    };
    if (!flowOverrides(fl).any()) {
        app.tell("This flow overrides nothing of its template. ");
        return;
    }
    updateTemplate(fl.id, t) catch {
        app.tell("The template was not updated. ");
        return;
    };
    app.tell("Template updated: every flow made from it follows. ");
}

fn updateTemplate(fid: layout.model.ObjectId, t: layout.model.StyleTemplate) !void {
    const m = &doc.state.model;
    const f = m.flows.items[m.flowIndex(fid) orelse return];
    doc.hist.beginStep();
    if (!f.style.eql(t.text)) {
        const own = m.textStyle(refId(f.style)).*;
        if (own.em_size) |em| try doc.hist.join(m, .setEmSize, .{ refId(t.text), em }) else try doc.hist.join(m, .setCapHeight, .{ refId(t.text), own.cap_height });
    }
    if (layout.model.optId(f.paragraph_default)) |pid| if (layout.model.optId(t.paragraph)) |tp| if (pid != tp) {
        if (m.paraStyle(pid)) |own| if (m.paraStyle(tp)) |shared| {
            _ = shared;
            _ = try doc.hist.join(m, .setParagraphStyle, .{ tp, own.* });
        };
    };
    if (f.leading) |l| _ = try doc.hist.join(m, .setTemplateLeading, .{ t.id, @as(?layout.model.Leading, l) });
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, refId(t.text), optId(t.paragraph), @as(?layout.model.Leading, null), t.id });
}

/// A new style template from the flow's style; the flow then takes it.
pub fn flowStyleSaveTemplate() void {
    const tr = flowStyleTrack() orelse return;
    const fl = flowStyled(tr[0], tr[1]) orelse return;
    saveTemplate(fl.id) catch {
        app.tell("The style template was not made. ");
        return;
    };
    app.tell("Saved as a style template: new flows can be made from it. ");
}

fn saveTemplate(fid: layout.model.ObjectId) !void {
    const m = &doc.state.model;
    const f = m.flows.items[m.flowIndex(fid) orelse return];
    const lead = m.flowLeading(f);
    var nb: [32]u8 = undefined;
    const tname = m.freshName(&nb, .flows, "Template");
    var b1: [64]u8 = undefined;
    const text = try app.act(.copyStyle, .{ refId(f.style), std.fmt.bufPrint(&b1, "{s} text", .{tname}) catch "Template text" });
    var b2: [64]u8 = undefined;
    const para: ?layout.model.ParaId = if (layout.model.optId(f.paragraph_default)) |p| try doc.hist.join(m, .copyParagraphStyle, .{ p, std.fmt.bufPrint(&b2, "{s} paragraph", .{tname}) catch "Template paragraph" }) else null;
    const tid = try doc.hist.join(m, .addStyleTemplate, .{ tname, text, para, lead });
    _ = try doc.hist.join(m, .setFlowStyle, .{ fid, text, para, @as(?layout.model.Leading, null), tid });
}

/// The flow style: its template (choosing another takes that one's
/// styles), and its text size, leading and paragraph settings, each the
/// template's unless the flow overrides it (marked *); Update style for
/// all flows, Clear overrides, Save as template.
pub fn flowStyleProperties(pi: Parent, ri: usize) !void {
    const fl = flowStyled(pi, ri) orelse return;
    const saved_group = app.pushGroup("flow-style");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    app.heading("Flow style", .{}, 3000);
    // Its own box: the fields it shares with Text style and Paragraph
    // keep ids apart from theirs.
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .id_extra = 3000 });
    defer box.deinit();
    const fid = fl.id;
    const t = flowTemplate(fl);
    const o = flowOverrides(fl);
    if (m.templates.items.len > 0) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3001 });
        defer row.deinit();
        app.prop_marked = o.any();
        app.propName("From template");
        const a = dvui.currentWindow().arena();
        const names = try a.alloc([]const u8, m.templates.items.len);
        var choice: usize = 0;
        for (m.templates.items, names, 0..) |tt, *n, k| {
            n.* = doc.state.model.nameOf(tt);
            if (tt.id == layout.model.refId(fl.template)) choice = k;
        }
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 3001 })) {
            const tt = m.templates.items[choice].*;
            _ = try app.act(.setFlowStyle, .{ fid, refId(tt.text), optId(tt.paragraph), @as(?layout.model.Leading, null), tt.id });
            return;
        }
    }
    if (t != null and o.any()) {
        app.actionButton(@src(), "flow-style.update-style-for-all-flows", null, 0, .{ .expand = .horizontal, .id_extra = 3002 });
        app.actionButton(@src(), "flow-style.clear-overrides", null, 0, .{ .expand = .horizontal, .id_extra = 3003 });
    }
    app.actionButton(@src(), "flow-style.save-as-template", null, 0, .{ .expand = .horizontal, .id_extra = 3006 });
    // Its text size: an override makes it a text style of its own.
    if (styleSizeFields(refId(fl.style), false, o.size)) |e| {
        doc.hist.beginStep();
        const own = try flowOwnText(fid);
        try joinSize(own, e);
        return;
    }
    // Its leading, kept as typed; "auto" takes the template's.
    {
        const em = style_props.styleEmMm(refId(fl.style));
        app.prop_marked = o.leading;
        if (leadingProp(app.asElement("track.leading"), m.flowLeading(fl), em, 3004)) |edit| {
            switch (edit) {
                .auto => _ = try app.act(.setFlowStyle, .{ fid, refId(fl.style), optId(fl.paragraph_default), @as(?layout.model.Leading, null), refId(fl.template) }),
                .quantity => |l| if ((l.resolve(em) orelse 0) > 0.01) {
                    _ = try app.act(.setFlowStyle, .{ fid, refId(fl.style), optId(fl.paragraph_default), @as(?layout.model.Leading, l), refId(fl.template) });
                } else {
                    app.tell("That leading is too small: baselines must be apart. ");
                },
            }
            return;
        }
        const region = m.regionsIn(pi)[ri];
        const pt = region.pitchMm() / layout.model.mm_per_pt;
        const em_pt = em / layout.model.mm_per_pt;
        const extra = pt - em_pt;
        app.propText(app.asElement("track.baselines"), "{d:.2} mm ({d:.1} pt; size {d:.1} pt {s} {d:.1})", .{ region.pitchMm(), pt, em_pt, if (extra >= 0) "+" else "−", @abs(extra) }, 3005);
    }
    // The paragraph settings its paragraphs take (each may have its own
    // style instead: Paragraph, below); an override makes them a copy.
    if (layout.model.optId(fl.paragraph_default)) |pid| if (m.paraStyle(pid)) |p| {
        var ps = p.*;
        const ref: ?*const layout.model.ParagraphStyle = if (t) |tt| (if (layout.model.optId(tt.paragraph)) |tp| m.paraStyle(tp) else null) else null;
        if (style_props.paragraphFields(&ps, 2000, ref)) {
            doc.hist.beginStep();
            const own = (try flowOwnParagraph(fid)) orelse return;
            _ = try doc.hist.join(m, .setParagraphStyle, .{ own, ps });
        }
    };
}

/// A text layout's leading: typed fixed ("12pt", "5mm") or relative to
/// its style's font size ("+2pt", "+3mm", "+10%", "120%"); "auto" for the
/// style's own line spacing. Below it, what it comes to.
pub fn leadingProps(pi: Parent, ri: usize) void {
    const region = doc.state.model.regionsIn(pi)[ri];
    const sid = layout.model.optId(region.style) orelse return;
    if (doc.state.model.styleIndex(sid) == null) return;
    const em = style_props.styleEmMm(sid);
    if (leadingProp(app.asElement("track.leading"), region.leading, em, 4)) |edit| switch (edit) {
        .auto => if (canvas_arrays.styleLinePitch(sid)) |p| app.act(.setLeading, .{ pi, ri, null, p }) catch {},
        .quantity => |l| app.act(.setLeading, .{ pi, ri, l, l.resolve(em) orelse 0 }) catch {
            app.tell("That leading is too small: baselines must be apart. ");
        },
    };
    const pt = region.pitchMm() / layout.model.mm_per_pt;
    const em_pt = em / layout.model.mm_per_pt;
    const extra = pt - em_pt;
    app.propText(app.asElement("track.baselines"), "{d:.2} mm ({d:.1} pt; size {d:.1} pt {s} {d:.1})", .{ region.pitchMm(), pt, em_pt, if (extra >= 0) "+" else "−", @abs(extra) }, 4000);
}

/// A style's size, two ways: as a point size (its em, as other software
/// gives it) and as cap height (Graven's own), each shown as its font
/// resolves it. Typing either sets the style by that one; the one that
/// sets it is shown plain, the other muted.
pub fn styleSizeProps(sid: layout.model.StyleId, default: bool) !void {
    if (styleSizeFields(sid, default, null)) |e| applySize(sid, e);
}

/// A size typed into `styleSizeFields`.
const SizeEdit = union(enum) { em: f64, cap: f64 };

fn applySize(sid: layout.model.StyleId, e: SizeEdit) void {
    switch (e) {
        .em => |em| app.act(.setEmSize, .{ sid, em }) catch {},
        .cap => |c| app.act(.setCapHeight, .{ sid, c }) catch {},
    }
    if (doc.state.label_style == sid) doc.state.label_style_set = true;
}

/// As `applySize`, joined to the step under way.
fn joinSize(sid: layout.model.StyleId, e: SizeEdit) !void {
    switch (e) {
        .em => |em| try doc.hist.join(&doc.state.model, .setEmSize, .{ sid, em }),
        .cap => |c| try doc.hist.join(&doc.state.model, .setCapHeight, .{ sid, c }),
    }
}

/// The size fields of `styleSizeProps`; what was typed, not applied.
/// `marked`: both shown as overrides.
fn styleSizeFields(sid: layout.model.StyleId, default: bool, marked: ?bool) ?SizeEdit {
    var edit: ?SizeEdit = null;
    const style = doc.state.model.textStyle(sid).*;
    const ctx = if (doc.state.labels) |*l| l.context(sid) else null;
    const cap = if (ctx) |c| c.cap_height else style.cap_height;
    const em_mm = style.em_size orelse if (ctx) |c| cap * @as(f64, @floatFromInt(c.text.upem)) / layout.legend.capUnits(c.text) else cap / layout.model.cap_per_em;
    const by_em = style.em_size != null;
    const muted: dvui.Options = .{ .color_text = .{ .color = words.ink(.quiet) } };
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 1 });
        defer row.deinit();
        app.prop_marked = marked orelse false;
        app.propName("Size, pt");
        const pt0 = @round(em_mm / layout.model.mm_per_pt * 100) / 100;
        const opts: dvui.Options = .{ .expand = .horizontal, .font = app.styled(.theme(.body), default), .id_extra = 1 };
        if (accepted.numberField(@src(), f64, pt0, 0.5, 2000, if (by_em) opts else opts.override(muted))) |pt| edit = .{ .em = pt * layout.model.mm_per_pt };
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 2 });
        defer row.deinit();
        app.prop_marked = marked orelse false;
        app.propName("Cap height, mm");
        const c0 = @round(cap * 1000) / 1000;
        const opts: dvui.Options = .{ .expand = .horizontal, .font = app.styled(.theme(.body), default), .id_extra = 2 };
        if (accepted.numberField(@src(), f64, c0, 0.1, 200, if (by_em) opts.override(muted) else opts)) |c| edit = .{ .cap = c };
    }
    return edit;
}

/// An editable text property. Returns the new text once accepted (Enter,
/// or leaving the field), not empty; the model copies it.
/// A leading row: kept as typed, its unit in a pop-up beside it (see
/// `accepted.quantityField`); "auto" for none of its own. `em` is the font
/// size its relative values are of.
fn leadingProp(name: []const u8, lead: ?layout.model.Leading, em: ?f64, n: usize) ?accepted.QuantityEdit {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    app.propName(name);
    accepted.measure_id = accepted.current_id;
    return accepted.quantityField(@src(), lead, layout.units.pt, em, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
}
