const std = @import("std");
const title_bar = @import("title_bar.zig");
const dvui = @import("dvui");
const fitted = @import("fitted.zig");
const chrome = @import("chrome.zig");
const redraw = @import("redraw.zig");
const layout = @import("graven_layout");
const words = @import("words.zig");
const refId = layout.model.refId;
const glyphic = @import("graven_glyphic");
const icons = @import("icons.zig");
const menus = @import("menus.zig");
const display = @import("display.zig");
const accepted = @import("fields.zig");
const ui_labels = @import("labels.zig");
const i18n = @import("i18n.zig");
const eq_edit = @import("eq_edit.zig");
const Parent = layout.model.Parent;
const app = @import("main.zig");
const doc = @import("doc.zig");
const writing = @import("writing.zig");
const flow_view = @import("flow/root.zig");
const flow_edit = flow_view.edit;
const canvas_arrays = @import("canvas/arrays.zig");

pub fn trackFlowProperties(pi: Parent, ri: usize) !void {
    const region = doc.state.model.regionsIn(pi)[ri];
    var alignment = region.alignment;
    var indent = doc.state.model.trackIndent(pi, ri);
    var gap = region.gapU();
    var changed = false;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 20 });
        defer row.deinit();
        app.propName(app.asElement("track.content"));
        const names = [_][]const u8{ "From the start", "Centered", "Back from the end" };
        var choice: usize = @backingInt(alignment);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 20 })) {
            alignment = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    var buf: [32]u8 = undefined;
    // Empty is none; one length each.
    if (app.sizesProp(app.asElement("track.indent"), if (indent > 0) std.fmt.bufPrint(&buf, "{d}", .{indent}) catch "" else "any", 21)) |list| if (list.len <= 1) {
        indent = if (list.len == 1) list[0] else 0;
        changed = true;
    };
    if (region.kind != .track) if (app.sizesProp(app.elementLabel("track.gap", if (region.major() == .row) null else "Column gap, u"), if (gap > 0) std.fmt.bufPrint(&buf, "{d}", .{gap}) catch "" else "any", 22)) |list| if (list.len <= 1) {
        gap = if (list.len == 1) list[0] else 0;
        changed = true;
    };
    if (changed) try app.act(.setTrackFlow, .{ pi, ri, alignment, indent, gap });
}

/// A paragraph style's settings as fields (alignment, indents, first
/// line, space before and after, extra between lines), into `ps`; whether
/// one changed. `n` sets them apart from another set in the same pane.
pub fn paragraphFields(ps: *layout.model.ParagraphStyle, n: usize, ref: ?*const layout.model.ParagraphStyle) bool {
    var changed = false;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 904 + n });
        defer row.deinit();
        app.prop_marked = if (ref) |r| r.alignment != ps.alignment else false;
        app.propName("Lines");
        const names = [_][]const u8{ "From the start", "Centered", "Back from the end", "Justified" };
        var choice: usize = @backingInt(ps.alignment);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 904 + n })) {
            ps.alignment = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    const pt_per_mm = 72.0 / 25.4;
    const fields = [_]struct { name: []const u8, field: []const u8, min: f64 }{
        .{ .name = "Indent at start, pt", .field = "indent_start", .min = 0 },
        .{ .name = "Indent at end, pt", .field = "indent_end", .min = 0 },
        .{ .name = "First line, pt", .field = "first", .min = -1000 },
        .{ .name = "Space before, pt", .field = "space_before", .min = 0 },
        .{ .name = "Space after, pt", .field = "space_after", .min = 0 },
        .{ .name = "Extra between lines, pt", .field = "line_gap", .min = 0 },
    };
    inline for (fields, 0..) |f, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 910 + k + n });
        defer row.deinit();
        app.prop_marked = if (ref) |r| @abs(@field(r, f.field) - @field(ps, f.field)) > 1e-9 else false;
        app.propName(f.name);
        const v: f64 = @field(ps, f.field) * pt_per_mm;
        if (accepted.numberField(@src(), f64, v, f.min, 1000, .{ .expand = .horizontal, .id_extra = 910 + k + n })) |nv| {
            @field(ps, f.field) = nv / pt_per_mm;
            changed = true;
        }
    }
    // What a line does about something taller than its font (a
    // display-style formula): the lines around break around it, it moves
    // down, or the spacing is fixed.
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 919 + n });
        defer row.deinit();
        app.prop_marked = if (ref) |r| r.tall != ps.tall else false;
        app.propName("Tall content");
        const names = [_][]const u8{ "Lines flow around it", "Its line moves down", "Fixed spacing (may overlap)" };
        var choice: usize = @backingInt(ps.tall);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 919 + n })) {
            ps.tall = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    // Rules above and below: a pen each (none for no rule), then, with
    // one, its weight, its offset from the text and its length.
    if (ruleFields("Rule above", &ps.rule_above, n, 940, if (ref) |r| &r.rule_above else null)) changed = true;
    if (ruleFields("Rule below", &ps.rule_below, n, 950, if (ref) |r| &r.rule_below else null)) changed = true;
    // The style Enter gives the paragraph after (FrameMaker's Next ¶ Tag).
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 920 + n });
        defer row.deinit();
        app.prop_marked = if (ref) |r| !r.next.eql(ps.next) else false;
        app.propName("Next paragraph");
        const styles = doc.state.model.paragraph_styles.items;
        const a = dvui.currentWindow().arena();
        const names = a.alloc([]const u8, styles.len + 1) catch return changed;
        names[0] = "The same";
        var choice: usize = 0;
        for (styles, names[1..], 1..) |st, *nm, k| {
            nm.* = doc.state.model.nameOf(st);
            if (layout.model.refId(ps.next) == st.id) choice = k;
        }
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 920 + n })) {
            ps.next = if (choice == 0) .{} else layout.space_list.refTo(layout.model.ParagraphStyle, styles[choice - 1]);
            changed = true;
        }
    }
    return changed;
}

/// A paragraph rule's fields (`label`: "Rule above" or "Rule below"), into
/// `rule`: its pen, chosen from the document's stroke styles (or a new
/// solid or dashed one), and with a pen its weight (as typed; "pen": the
/// pen's own width), its offset from the text (as typed) and its length.
/// Whether one changed.
fn ruleFields(comptime label: []const u8, rule: *layout.model.ParagraphRule, n: usize, base: usize, ref: ?*const layout.model.ParagraphRule) bool {
    const m = &doc.state.model;
    const a = dvui.currentWindow().arena();
    var changed = false;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = base + n });
        defer row.deinit();
        app.prop_marked = if (ref) |r| !r.pen.eql(rule.pen) else false;
        app.propName(label);
        const pens = m.stroke_styles.items;
        const names = a.alloc([]const u8, pens.len + 3) catch return false;
        names[0] = "None";
        var choice: usize = 0;
        for (pens, names[1 .. pens.len + 1], 1..) |st, *nm, k| {
            nm.* = doc.state.model.nameOf(st);
            if (layout.model.refId(rule.pen) == st.id) choice = k;
        }
        names[pens.len + 1] = "New solid pen";
        names[pens.len + 2] = "New dashed pen";
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = base + n })) {
            const black: layout.art.Color = .{ .r = 0, .g = 0, .b = 0 };
            const pt = layout.units.mm_per_pt;
            if (choice == 0) {
                rule.pen = .{};
            } else if (choice <= pens.len) {
                rule.pen = doc.state.model.refFor(layout.model.StrokeStyle, pens[choice - 1].id);
            } else if (choice == pens.len + 1) {
                rule.pen = doc.state.model.refFor(layout.model.StrokeStyle, app.act(.addStrokeStyle, .{ "Rule", layout.figure.Stroke{ .color = black, .width = layout.model.measure.mm(0.5 * pt) } }) catch return false);
            } else {
                rule.pen = doc.state.model.refFor(layout.model.StrokeStyle, app.act(.addStrokeStyle, .{ "Dashed rule", layout.figure.Stroke{ .color = black, .width = layout.model.measure.mm(0.5 * pt), .dash = &.{ 2, 1 } } }) catch return false);
            }
            changed = true;
        }
    }
    if (!rule.on()) return changed;
    var buf: [48]u8 = undefined;
    {
        app.prop_marked = if (ref) |r| !std.meta.eql(r.weight, rule.weight) else false;
        const shown = if (rule.weight) |w| w.format(&buf) else "pen";
        if (app.textProp(label ++ " weight", shown, base + 1 + n)) |typed| {
            const t = std.mem.trim(u8, typed, " ");
            if (std.ascii.eqlIgnoreCase(t, "pen") or std.ascii.eqlIgnoreCase(t, "auto")) {
                rule.weight = null;
                changed = true;
            } else if (layout.units.Quantity.parse(t, layout.units.pt)) |q| {
                if (q.needsReference() or q.value > 0) {
                    rule.weight = q;
                    changed = true;
                } else app.tell("A rule's weight is more than nothing. ");
            } else app.tell("Weight reads as 0.5pt, 0.2mm, +1pt, 200% or pen (the pen's own). ");
        }
    }
    {
        app.prop_marked = if (ref) |r| !std.meta.eql(r.offset, rule.offset) else false;
        if (app.textProp(label ++ " offset", rule.offset.format(&buf), base + 2 + n)) |typed| {
            if (layout.units.Quantity.parse(typed, layout.units.pt)) |q| {
                rule.offset = q;
                changed = true;
            } else app.tell("Offset reads as 2pt, 1mm, -1pt or 50% (of the line pitch). ");
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = base + 3 + n });
        defer row.deinit();
        app.prop_marked = if (ref) |r| r.length != rule.length else false;
        app.propName(label ++ " length");
        const names = [_][]const u8{ "The column", "Between the indents", "Under the text" };
        var choice: usize = @backingInt(rule.length);
        if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = base + 3 + n })) {
            rule.length = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    return changed;
}

/// The paragraph at the flow cursor (else the track's first): which
/// paragraph style it takes, and that style's settings, which every
/// paragraph in it shares. Lengths in points, as type is measured.
pub fn paragraphProperties(pi: Parent, ri: usize) !void {
    const saved_group = app.pushGroup("paragraph");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const at: usize = if (writing.flow()) |c| (if (c.parent.eql(pi) and c.region == ri) c.index else 0) else 0;
    app.heading("Paragraph", .{}, 900);
    const current = m.paragraphStyleAt(pi, ri, at);
    const a = dvui.currentWindow().arena();
    // What it is (body text or a heading of a level); its look comes
    // from the style below, or the flow style's for its kind.
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 905 });
        defer row.deinit();
        app.propName("Kind");
        const kinds = [_][]const u8{ "Body text", "Heading 1", "Heading 2", "Heading 3" };
        var choice: usize = @backingInt(m.paraKindAt(pi, ri, at));
        if (app.tdropdown(@src(), &kinds, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 905 })) {
            flow_edit.setParaKind(@fromBackingInt(@intCast(choice)), false);
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 901 });
        defer row.deinit();
        app.propName("Style");
        const names = try a.alloc([]const u8, m.paragraph_styles.items.len + 1);
        const flow_def = if (m.trackFlow(pi, ri)) |fl| fl.paragraph_default else null;
        names[0] = if (flow_def != null) "The flow style's" else "None (the track's alignment)";
        for (m.paragraph_styles.items, names[1..]) |ps, *n| n.* = doc.state.model.nameOf(ps);
        var choice: usize = if (current) |id| (if (m.paraIndex(id)) |x| x + 1 else 0) else 0;
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 901 })) {
            try app.act(.setParagraphAt, .{ pi, ri, at, if (choice == 0) null else m.paragraph_styles.items[choice - 1].id });
        }
    }
    // A new style from this paragraph's settings: its own button, below
    // (beside the dropdown it was pushed out of the pane).
    if (icons.button(@src(), .plus_circle, ui_labels.tip("paragraph.new-paragraph-style", false), .{ .id_extra = 902, .opts = .{ .gravity_x = 1, .tag = app.tagFor("new-paragraph-style") } })) {
        var buf: [32]u8 = undefined;
        const base: layout.model.ParagraphStyle = if (current) |cid| (if (m.paraStyle(cid)) |ps| ps.* else .{}) else .{};
        const nid = try app.act(.addParagraphStyle, .{ m.nextParagraphStyleName(&buf), base });
        _ = try doc.hist.join(m, .setParagraphAt, .{ pi, ri, at, nid });
    }
    // The settings show for any paragraph (the owner, 2026-11-23: space
    // before and after paragraphs are to be found here): one in no style
    // that is changed gets a style of its own, made with the change.
    const flow_default = if (m.trackFlow(pi, ri)) |fl| layout.model.optId(fl.paragraph_default) else null;
    var ps: layout.model.ParagraphStyle = if (current orelse flow_default) |cid| (if (m.paraStyle(cid)) |p| p.* else .{}) else .{};
    if (current) |cid| if (app.textProp("Name", m.nameOf(ps), 903)) |name| {
        _ = try app.actM(app.mergeKey(.{ "paragraph style", cid }), .renameObject, .{ ps.id, name });
        return;
    };
    const changed = paragraphFields(&ps, 0, null);
    if (changed) {
        if (current) |cid| {
            _ = try app.actM(app.mergeKey(.{ "paragraph style", cid }), .setParagraphStyle, .{ cid, ps });
        } else {
            var buf: [32]u8 = undefined;
            const nid = try app.act(.addParagraphStyle, .{ m.nextParagraphStyleName(&buf), ps });
            _ = try doc.hist.join(m, .setParagraphAt, .{ pi, ri, at, nid });
        }
    }
}

// The expression and its style ---------------------------------------------
//
// The object at the expression line's cursor, as glyphic parses the line:
// the parameters an element may override, each its override or (italic)
// what it takes from its style; a change rewrites that object's source in
// Graven's call form, `\set(scale: 1.2){x}`. Then the text style it is
// set in: its base and faces, and its rules, which can be edited.

const element_params = blk: {
    var n: usize = 0;
    for (std.enums.values(glyphic.Param)) |p| {
        if (glyphic.param.def(p).element) n += 1;
    }
    var out: [n]glyphic.Param = undefined;
    var k: usize = 0;
    for (std.enums.values(glyphic.Param)) |p| if (glyphic.param.def(p).element) {
        out[k] = p;
        k += 1;
    };
    break :blk out;
};

/// A parameter's name as the inspector shows it: "shift_x" as "Shift x".
fn paramLabel(buf: []u8, p: glyphic.Param) []const u8 {
    const name = @tagName(p);
    const n = @min(name.len, buf.len);
    for (name[0..n], buf[0..n], 0..) |c, *o, i| o.* = if (c == '_') ' ' else if (i == 0) std.ascii.toUpper(c) else c;
    return buf[0..n];
}

/// Edits a parameter value in place; true when it changed. Numbers in an
/// entry, choices in a dropdown, flags as a checkbox. `default` shows it
/// in italic (a value not set here).
fn valueEditor(p: glyphic.Param, v: *glyphic.Value, default: bool, n: usize) bool {
    const d = glyphic.param.def(p);
    switch (d.type) {
        .number => {
            if (accepted.numberField(@src(), f32, v.number, d.min, d.max, .{ .expand = .horizontal, .id_extra = n, .font = app.styled(.theme(.body), default) })) |x| {
                v.* = .{ .number = x };
                return true;
            }
        },
        .choice => {
            var c: usize = v.choice;
            if (app.tdropdown(@src(), d.choices, .{ .choice = &c }, .{}, .{ .expand = .horizontal, .id_extra = n, .font = app.styled(.theme(.body), default) }) and c != v.choice) {
                v.* = .{ .choice = @intCast(c) };
                return true;
            }
        },
        .flag => {
            var f = v.flag;
            if (app.tcheckbox(@src(), &f, null, .{ .id_extra = n })) {
                v.* = .{ .flag = f };
                return true;
            }
        },
        .name => dvui.labelNoFmt(@src(), v.name, .{}, .{ .id_extra = n }),
    }
    return false;
}

/// The text style the expression line's target is set in.
fn exprStyle(target: app.ExprTarget) ?layout.model.StyleId {
    return switch (target) {
        .run => |r| refId(doc.state.model.flowItems(r.parent, r.region)[r.item].what.run.style),
        .tile_track => |tt| for (doc.state.model.prototypeOf(tt.tile).tracks.items) |t| {
            if (t.id == tt.track) break refId(t.style);
        } else null,
    };
}

pub fn expressionProperties() !void {
    const saved_group = app.pushGroup("expression");
    defer app.popGroup(saved_group);
    const target = app.exprTarget() orelse return;
    const a = dvui.currentWindow().arena();
    const src = app.exprContent(target);
    const at: usize = if (app.expr_inspect) |ei| (if (ei.key == target.key()) @min(ei.offset, src.len) else src.len) else src.len;
    var e = try glyphic.Expr.init(a);
    var spans: glyphic.entry.Spans = .{};
    try glyphic.latex.parse(&e, &spans, src, if (target.isMath(&doc.state.model)) .math else .legend);
    app.heading("Expression object", .{}, 4000);
    if (writing.expression()) |q| if (q.target.key() == target.key()) {
        // What is edited, named the same way for a tile's slot and a run.
        var wb: [160]u8 = undefined;
        app.propText("Editing", "{s}", .{eq_edit.eqTargetName(&wb, q)}, 3990);
        // The chosen object's place among its neighbours, as drawn.
        if (eq_edit.eq_measure) |m| if (m.of.offset == q.offset and std.meta.eql(m.of.head, q.head) and std.meta.eql(m.of.head_end, q.head_end)) {
            const cap = if (m.cap > 0) m.cap else 1;
            if (m.gap_before) |g| app.propText("Gap before", "{d:.3} mm ({d:.3} cap)", .{ g, g / cap }, 3991) else app.propText("Gap before", "{s}", .{"first in its row"}, 3991);
            if (m.gap_after) |g| app.propText("Gap after", "{d:.3} mm ({d:.3} cap)", .{ g, g / cap }, 3992) else app.propText("Gap after", "{s}", .{"last in its row"}, 3992);
            app.propText("Baseline", "{d:.3} mm above the slot's", .{m.raised}, 3993);
            app.propText("Box", "{d:.3} wide, {d:.3} up, {d:.3} down, mm", .{ m.width, m.height, m.depth }, 3994);
        };
    };
    const head_id: ?glyphic.Id = if (writing.expression()) |q| (if (q.target.key() == target.key()) eq_edit.pickAt(&.{ .e = e, .spans = spans }, q) else null) else null;
    if (head_id orelse glyphic.entry.objectAt(&e, spans, at)) |id| {
        const n = e.node(id);
        app.propText("At the cursor", "{s} {s}", .{ @tagName(n.kind), n.text }, 4001);
        if (n.kind == .space or n.kind == .soft_hyphen) {
            app.propText("Overrides", "a space takes its style's", .{}, 4002);
        } else for (element_params, 0..) |p, k| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 4010 + k });
            defer row.deinit();
            var lb: [32]u8 = undefined;
            app.listItem("expression.param", @tagName(p));
            app.propName(paramLabel(&lb, p));
            const own = e.override(id, p);
            var v = own orelse glyphic.param.def(p).default;
            const changed = valueEditor(p, &v, own == null, 4100 + k);
            var cleared = false;
            if (own != null and icons.button(@src(), .x, ui_labels.get("typography.back-to-style"), .{ .id_extra = 4200 + k, .size = 14 })) cleared = true;
            if (!changed and !cleared) continue;
            if (cleared) e.clear(id, p) else e.set(id, p, v) catch continue;
            writing.setSource(target, try glyphic.entry.rewriteCall(a, src, spans.get(id), &e, id), at);
        }
    } else app.propText("At the cursor", "nothing: put the cursor in the expression line", .{}, 4001);
    if (exprStyle(target)) |sid| if (doc.state.model.styleIndex(sid) != null) try styleRuleProperties(sid);
}

const kind_names = blk: {
    const fields = @typeInfo(glyphic.Kind).@"enum".field_names;
    var out: [fields.len + 1][]const u8 = undefined;
    out[0] = "every object";
    for (fields, 1..) |f, i| out[i] = f;
    break :blk out;
};

const param_names = @typeInfo(glyphic.Param).@"enum".field_names;

/// A text style: what it is based on, its faces (set in the Fonts
/// window), and its rules, each a parameter for every object or one kind:
/// edited, removed, added.
fn styleRuleProperties(sid: layout.model.StyleId) !void {
    const saved_group = app.pushGroup("expression.rule");
    defer app.popGroup(saved_group);
    const st = doc.state.model.textStyle(sid).*;
    app.headingAs("expression.style", "Text style {s}", .{doc.state.model.nameOf(st)}, 4500);
    try flow_view.styleSizeProps(sid, false);
    if (st.base.obj() != null) if (doc.state.model.styleIndex(refId(st.base))) |bi| app.propText("Based on", "{s}", .{doc.state.model.nameOf(doc.state.model.styles.items[bi])}, 4501);
    if (st.faces.items.len == 0) app.propValue("Faces", true, "{s}", .{if (st.base.obj() != null) "its base's" else "the default face"}, 4502);
    for (st.faces.items, 0..) |f, k| app.propText(app.faceItem("expression.style.face", f.role), "{s} {s}", .{ f.font.family, f.font.style }, @as(usize, 4503) + @min(k, 30));
    {
        var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .id_extra = 4540 });
        defer box.deinit();
        styleFeatureProps(sid);
    }
    try styleRules(sid);
}

/// A style's rules, each editable, and Add a rule.
fn styleRules(sid: layout.model.StyleId) !void {
    const saved_group = app.pushGroup("style.rules");
    defer app.popGroup(saved_group);
    const st = doc.state.model.textStyle(sid).*;
    app.propValue("Rules", st.rules.items.len == 0, "{s}", .{if (st.rules.items.len == 0) "none: its base's and glyphic's defaults" else ""}, 4590);
    for (st.rules.items, 0..) |r, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 4600 + k });
        defer row.deinit();
        const key = app.mergeKey(.{ "style rule", sid, k });
        var tb: [32]u8 = undefined;
        app.next_element = std.fmt.allocPrint(dvui.currentWindow().arena(), "style.rules.{d}.kind", .{k + 1}) catch null;
        app.tagParent(std.fmt.bufPrint(&tb, "rule {d} kind", .{k + 1}) catch "rule");
        var kind_choice: usize = if (r.kind) |kd| @as(usize, @backingInt(kd)) + 1 else 0;
        if (app.tdropdown(@src(), &kind_names, .{ .choice = &kind_choice }, .{}, .{ .id_extra = 4700 + k, .min_size_content = .{ .w = 90 } })) {
            const kind: ?glyphic.Kind = if (kind_choice == 0) null else @fromBackingInt(@intCast(kind_choice - 1));
            _ = app.actM(key, .setStyleRule, .{ sid, r.kind, r.param, null }) catch {};
            _ = app.actM(key, .setStyleRule, .{ sid, kind, r.param, @as(?glyphic.Value, r.value) }) catch {};
            return;
        }
        app.next_element = std.fmt.allocPrint(dvui.currentWindow().arena(), "style.rules.{d}.parameter", .{k + 1}) catch null;
        app.tagParent(std.fmt.bufPrint(&tb, "rule {d} parameter", .{k + 1}) catch "rule");
        var param_choice: usize = @backingInt(r.param);
        if (app.tdropdown(@src(), param_names, .{ .choice = &param_choice }, .{}, .{ .id_extra = 4800 + k, .min_size_content = .{ .w = 110 } })) {
            const p: glyphic.Param = @fromBackingInt(@intCast(param_choice));
            _ = app.actM(key, .setStyleRule, .{ sid, r.kind, r.param, null }) catch {};
            _ = app.actM(key, .setStyleRule, .{ sid, r.kind, p, @as(?glyphic.Value, glyphic.param.def(p).default) }) catch {};
            return;
        }
        var v = r.value;
        {
            // Its own box, tagged, so the value is found apart from the row.
            var vb = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = 4950 + k, .gravity_y = 0.5 });
            defer vb.deinit();
            app.next_element = std.fmt.allocPrint(dvui.currentWindow().arena(), "style.rules.{d}.value", .{k + 1}) catch null;
            app.tagParent(std.fmt.bufPrint(&tb, "rule {d} value", .{k + 1}) catch "rule");
            if (valueEditor(r.param, &v, false, 4900 + k)) {
                _ = app.actM(key, .setStyleRule, .{ sid, r.kind, r.param, @as(?glyphic.Value, v) }) catch {};
            }
        }
        if (icons.button(@src(), .trash, ui_labels.get("style.rules.remove-rule"), .{ .id_extra = 5000 + k, .size = 14 })) {
            _ = app.act(.setStyleRule, .{ sid, r.kind, r.param, null }) catch {};
            return;
        }
    }
    app.keyButton(@src(), "add-a-rule", app.idArg(sid), .{ .id_extra = 5100, .margin = .{ .y = 4 } });
}

/// A style's em (its font size), mm, as its font resolves it.
pub fn styleEmMm(sid: layout.model.StyleId) f64 {
    const style = doc.state.model.textStyle(sid).*;
    const ctx = if (doc.state.labels) |*l| l.context(sid) else null;
    const cap = if (ctx) |c| c.cap_height else style.cap_height;
    return style.em_size orelse if (ctx) |c| cap * @as(f64, @floatFromInt(c.text.upem)) / layout.legend.capUnits(c.text) else cap / layout.model.cap_per_em;
}

/// Leading is kept as typed, with its unit (the owner, 2026-11-23: values
/// keep their units and are converted when needed, not once on entry): a
/// layout whose style's size has changed since gets its baselines re-spaced,
/// joined to the change that moved them, so one undo takes both back.
pub fn followLeading() void {
    // Only once the styles are resolved: until then sizes are guesses.
    if (doc.state.labels == null) return;
    for (0..doc.state.model.parentCount()) |k| for (doc.state.model.regionsIn(doc.state.model.parentAt(k)), 0..) |rg, ri| {
        const pi = doc.state.model.parentAt(k);
        if (rg.style.obj() == null) continue;
        const sid = layout.model.refId(rg.style);
        if (doc.state.model.styleIndex(sid) == null) continue;
        const fl = doc.state.model.trackFlow(pi, ri);
        const flow_styled = if (fl) |f| f.style.obj() != null else false;
        const flow_lead = if (fl) |f| doc.state.model.flowLeading(f) else null;
        if (flow_styled and flow_lead == null) {
            // The flow style's leading is its font's own: auto.
            if (canvas_arrays.styleLinePitch(sid)) |lp| if (rg.leading != null or @abs(lp - rg.pitchMm()) > 1e-6) {
                _ = doc.hist.join(&doc.state.model, .setLeading, .{ pi, ri, null, lp }) catch {};
            };
            continue;
        }
        const lead = if (flow_styled) flow_lead else rg.leading;
        const want = if (lead) |l| (l.resolve(styleEmMm(sid)) orelse continue) else continue;
        if (!(want > 0.01) or @abs(want - rg.pitchMm()) < 1e-9) continue;
        _ = doc.hist.join(&doc.state.model, .setLeading, .{ pi, ri, lead, want }) catch {};
    };
}

// Style templates and flow styles (decided 2026-11-23, the owner; shared
// styles with overrides, after FrameMaker's catalogs, the same evening) --
//
// A document has style templates, Default first. A template holds a text
// style, a paragraph style and a leading: the document's own, shared by
// every flow made from it, so changing them changes all those flows. A
// flow may override them (Properties, Flow style: fields marked *): a text
// style of its own based on the template's, a copy of its paragraph style,
// a leading of its own. "Update style for all flows" puts a flow's
// overrides into its template; "Clear overrides" drops them.

/// The Default style template, made (in the step under way) when the
/// document has none: the label style, a paragraph style of plain
/// settings, the font's own leading.
pub fn defaultTemplate() !layout.model.ObjectId {
    if (doc.state.model.templates.items.len > 0) return doc.state.model.templates.items[0].id;
    const text = try app.labelStyle();
    const para = try doc.hist.join(&doc.state.model, .addParagraphStyle, .{ "Default paragraph", layout.model.ParagraphStyle{} });
    return try doc.hist.join(&doc.state.model, .addStyleTemplate, .{ "Default", text, @as(?layout.model.ParaId, para), @as(?layout.model.Leading, null) });
}

/// A style choice. With `inherited` (a tile's slot), the first entry takes
/// the prototype's style and `own` is the tile's, if any; without, `own` is
/// the style itself. Returns the choice when it changes: a style, or null
/// for the prototype's.
pub fn styleChoice(own: ?layout.model.StyleId, inherited: ?layout.model.StyleId, n: usize) ??layout.model.StyleId {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n });
    defer row.deinit();
    app.propName("Style");
    const styles = doc.state.model.styles.items;
    if (styles.len == 0) {
        words.text(@src(), "none", .{}, .{});
        return null;
    }
    const first: usize = if (inherited != null) 1 else 0;
    const names = dvui.currentWindow().arena().alloc([]const u8, first + styles.len) catch return null;
    if (inherited) |s| names[0] = words.fmt("Prototype's: {s}", .{if (doc.state.model.styleIndex(s)) |x| doc.state.model.nameOf(styles[x]) else "?"});
    for (styles, names[first..]) |s, *nm| nm.* = doc.state.model.nameOf(s);
    var choice: usize = if (own) |s| first + (doc.state.model.styleIndex(s) orelse 0) else 0;
    const before = choice;
    if (!app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n }) or choice == before) return null;
    if (choice < first) return @as(?layout.model.StyleId, null);
    return @as(?layout.model.StyleId, styles[choice - first].id);
}

// Process profiles --------------------------------------------------------------
//
// How panels are made (see layout's process.zig): the document's profiles in
// the Browser, each with its class, its process's parameters and its limits
// (from the parameters, or overridden), and a panel's choice of one in its
// Fabrication.

/// The document's text styles: how many, and new ones: a plain style, or
/// one from a math font package (its faces and rules), to base others on.
pub fn stylesProperties() !void {
    const saved_group = app.pushGroup("styles");
    defer app.popGroup(saved_group);
    app.propText("Text styles", "{d}", .{doc.state.model.styles.items.len}, 1);
    // Styles are made and managed in Settings › Styles (Mnemopyx,
    // 2026-12-15); a text style chosen here shows its settings.
    app.keyButton(@src(), "manage-styles", 0, .{ .expand = .horizontal, .id_extra = 2, .margin = .{ .y = 6 } });
    app.keyButton(@src(), "add-a-style", 0, .{ .expand = .horizontal, .id_extra = 3, .margin = .{ .y = 2 } });
    app.heading("From a math package", .{}, 10);
    for (layout.fonts.packages, 0..) |pkg, i| {
        var lb: [64]u8 = undefined;
        app.keyButtonText(@src(), ui_labels.fmt(&lb, "styles.package.add", .{pkg.name}), @intCast(i), .{ .expand = .horizontal, .id_extra = 11 + i, .tag = app.listTag("styles.package", pkg.name) });
    }
}

pub fn styleNamed(name: []const u8) ?layout.model.StyleId {
    for (doc.state.model.styles.items) |st| if (std.mem.eql(u8, doc.state.model.nameOf(st), name)) return st.id;
    return null;
}

/// A text style: its name, what it is based on, its size and line pitch,
/// its text face (by family and style, as the document names it), its
/// other faces, and its rules.
pub fn styleProperties(sid: layout.model.StyleId) !void {
    const saved_group = app.pushGroup("style");
    defer app.popGroup(saved_group);
    const si = doc.state.model.styleIndex(sid) orelse return;
    const st = doc.state.model.styles.items[si].*;
    if (app.textProp("Name", doc.state.model.nameOf(st), 1)) |name| app.actM(app.mergeKey(.{ "style name", sid }), .renameStyle, .{ sid, name }) catch {};
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 2 });
        defer row.deinit();
        app.propName("Based on");
        const ar = dvui.currentWindow().arena();
        var names: std.ArrayList([]const u8) = .empty;
        var ids: std.ArrayList(layout.model.StyleId) = .empty;
        try names.append(ar, "nothing");
        try ids.append(ar, .none);
        for (doc.state.model.styles.items) |o| if (o.id != sid) {
            try names.append(ar, doc.state.model.nameOf(o));
            try ids.append(ar, o.id);
        };
        var choice: usize = std.mem.indexOfScalar(layout.model.StyleId, ids.items, refId(st.base)) orelse 0;
        if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and ids.items[choice] != refId(st.base)) {
            app.act(.setStyleBase, .{ sid, ids.items[choice] }) catch {
                app.tell("That would base the style on itself. ");
            };
        }
    }
    try flow_view.styleSizeProps(sid, false);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3 });
        defer row.deinit();
        app.propName("Line pitch, cap heights");
        // Empty: from its text face.
        var buf: [32]u8 = undefined;
        const shown: []const u8 = if (st.line_pitch) |lp| std.fmt.bufPrint(&buf, "{d}", .{lp}) catch "" else "";
        var te = fitted.entry(@src(), .{ .text_initial = shown, .placeholder = "from its face" }, .{ .expand = .horizontal, .id_extra = 3 });
        defer te.deinit();
        if (accepted.take(?f64, te, shown, {}, struct {
            fn read(_: void, text: []const u8) accepted.Reading(?f64) {
                const typed = std.mem.trim(u8, text, " ");
                if (typed.len == 0) return .{ .value = null };
                const v = std.fmt.parseFloat(f64, typed) catch return .{ .no = accepted.not_a_number };
                return if (v > 0) .{ .value = v } else .{ .no = accepted.out_of_range };
            }
        }.read)) |v| app.act(.setLinePitch, .{ sid, v }) catch {};
    }
    app.heading("Faces", .{}, 20);
    const text_face = st.face("text");
    if (app.textProp("Text face family", if (text_face) |f| f.family else "", 21)) |fam| {
        app.actM(app.mergeKey(.{ "text face", sid }), .setStyleFace, .{ sid, "text", @as(?layout.model.FontName, .{ .family = fam, .style = if (text_face) |f| f.style else "Regular" }) }) catch {};
    }
    if (text_face) |tf| if (app.textProp("Text face style", tf.style, 22)) |sty| {
        app.actM(app.mergeKey(.{ "text face", sid }), .setStyleFace, .{ sid, "text", @as(?layout.model.FontName, .{ .family = tf.family, .style = sty }) }) catch {};
    };
    for (st.faces.items, 0..) |f, k| {
        if (std.mem.eql(u8, f.role, "text")) continue;
        app.propText(app.faceItem("style.face", f.role), "{s} {s}", .{ f.font.family, f.font.style }, 30 + k);
    }
    app.keyButton(@src(), "fonts-every-face", 0, .{ .expand = .horizontal, .id_extra = 29, .margin = .{ .y = 4 } });
    styleFeatureProps(sid);
    try styleRules(sid);
}

/// A style's value for `p`: its own rule for every object, else its
/// base's, else glyphic's default; and whether it is its own.
fn styleParam(sid: layout.model.StyleId, p: glyphic.Param) struct { value: glyphic.Value, own: bool } {
    var at = sid;
    var depth: usize = 0;
    while (doc.state.model.styleIndex(at)) |i| : (depth += 1) {
        const st = doc.state.model.styles.items[i].*;
        for (st.rules.items) |r| if (r.kind == null and r.param == p) return .{ .value = r.value, .own = at == sid };
        if (st.base.obj() == null or depth > 32) break;
        at = layout.model.refId(st.base);
    }
    return .{ .value = glyphic.param.def(p).default, .own = false };
}

/// A text style's OpenType features: ligatures on or off (off unless set),
/// and any others by tag. Each is a rule of the style, for every object.
fn styleFeatureProps(sid: layout.model.StyleId) void {
    const saved_group = app.pushGroup("typography");
    defer app.popGroup(saved_group);
    app.heading("Typography", .{}, 40);
    {
        const lig = styleParam(sid, .ligatures);
        var on = lig.value.flag;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 41 });
        defer row.deinit();
        if (app.tcheckbox(@src(), &on, "Ligatures", .{ .id_extra = 41 })) {
            app.act(.setStyleRule, .{ sid, @as(?glyphic.Kind, null), glyphic.Param.ligatures, @as(?glyphic.Value, .{ .flag = on }) }) catch {};
        }
    }
    {
        const ft = styleParam(sid, .features);
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 42 });
        defer row.deinit();
        app.propName("OpenType features");
        var te = fitted.entry(@src(), .{ .text_initial = ft.value.name, .placeholder = "smcp onum ss01 -kern" }, .{ .expand = .horizontal, .id_extra = 42, .font = app.styled(.theme(.body), !ft.own) });
        defer te.deinit();
        if (accepted.takeText(te, ft.value.name)) |typed| {
            const t = std.mem.trim(u8, typed, " ");
            app.act(.setStyleRule, .{ sid, @as(?glyphic.Kind, null), glyphic.Param.features, @as(?glyphic.Value, if (t.len == 0) null else .{ .name = t }) }) catch {};
        }
    }
}

/// Edits how an art layer is painted: its fill's colours (one, or a
/// gradient's two ends) and its edge's colour and width. Returns the new
/// paint when it changes.
pub fn paintEditor(paint: layout.art.Paint, n: usize) ?layout.art.Paint {
    var p = paint;
    var changed = false;
    // The kind of fill: none, one colour, or a gradient between two; a
    // change keeps the colours it has.
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 10 });
        defer row.deinit();
        app.propName("Fill kind");
        const kinds = [_][]const u8{ "none", "one color", "a gradient" };
        var choice: usize = @backingInt(std.meta.activeTag(p.fill));
        if (app.tdropdown(@src(), &kinds, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != @backingInt(std.meta.activeTag(p.fill))) {
            const first: layout.art.Color = switch (p.fill) {
                .none => .hex("#ffffff"),
                .solid => |c| c,
                .linear => |l| l.start,
                .image => |im| im.tint,
            };
            const last: layout.art.Color = switch (p.fill) {
                .linear => |l| l.end,
                else => first,
            };
            p.fill = switch (choice) {
                0 => .none,
                1 => .{ .solid = first },
                else => .{ .linear = .{ .from = .{ .x = 0.5, .y = 1 }, .to = .{ .x = 0.5, .y = 0 }, .start = first, .end = last } },
            };
            changed = true;
        }
    }
    if (p.fill == .linear) {
        // Its direction across the shape's box (0 to 1 each way, y up).
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 11 });
        defer row.deinit();
        app.propName("Gradient runs");
        const Dir = struct { name: []const u8, from: [2]f64, to: [2]f64 };
        const dirs = [_]Dir{
            .{ .name = "top to bottom (back to front)", .from = .{ 0.5, 1 }, .to = .{ 0.5, 0 } },
            .{ .name = "bottom to top", .from = .{ 0.5, 0 }, .to = .{ 0.5, 1 } },
            .{ .name = "left to right", .from = .{ 0, 0.5 }, .to = .{ 1, 0.5 } },
            .{ .name = "right to left", .from = .{ 1, 0.5 }, .to = .{ 0, 0.5 } },
        };
        var names: [dirs.len + 1][]const u8 = undefined;
        for (dirs, 0..) |d, k| names[k] = d.name;
        names[dirs.len] = "as drawn";
        const l = p.fill.linear;
        var choice: usize = dirs.len;
        for (dirs, 0..) |d, k| {
            if (l.from.x == d.from[0] and l.from.y == d.from[1] and l.to.x == d.to[0] and l.to.y == d.to[1]) choice = k;
        }
        const shown = choice;
        if (app.tdropdown(@src(), names[0 .. dirs.len + @intFromBool(shown == dirs.len)], .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice != shown and choice < dirs.len) {
            p.fill.linear.from = .{ .x = dirs[choice].from[0], .y = dirs[choice].from[1] };
            p.fill.linear.to = .{ .x = dirs[choice].to[0], .y = dirs[choice].to[1] };
            changed = true;
        }
    }
    switch (p.fill) {
        .none => app.propText("Fill", "none", .{}, n),
        .image => app.propText("Fill", "an image", .{}, n),
        .solid => |c| if (colourEntry("Fill", c, false, n)) |v| {
            p.fill = .{ .solid = v.? };
            changed = true;
        },
        .linear => |l| {
            if (colourEntry("Gradient from", l.start, false, n)) |v| {
                p.fill.linear.start = v.?;
                changed = true;
            }
            if (colourEntry("Gradient to", l.end, false, n + 1)) |v| {
                p.fill.linear.end = v.?;
                changed = true;
            }
        },
    }
    if (colourEntry("Edge", p.edge, true, n + 2)) |v| {
        p.edge = v;
        changed = true;
    }
    if (p.edge != null) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 3 });
        defer row.deinit();
        app.propName("Edge width, mm");
        if (accepted.numberField(@src(), f64, p.edge_width, 0, 5, .{ .expand = .horizontal, .id_extra = n + 3 })) |v| {
            p.edge_width = v;
            changed = true;
        }
    }
    return if (changed) p else null;
}

/// A colour as "#rrggbb", with a swatch. Returns a new colour once what is
/// typed is one, or null (`allow_none`, emptied) for no colour.
pub fn colourEntry(name: []const u8, colour: ?layout.art.Color, allow_none: bool, n: usize) ??layout.art.Color {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    app.prop_plain = true;
    app.propName(name);
    var swatch = dvui.box(@src(), .{}, .{
        .min_size_content = .{ .w = 16, .h = 16 },
        .gravity_y = 0.5,
        .margin = .{ .w = 6 },
        .border = .all(1),
        .color_border = .{ .color = app.colors.chrome_muted },
        .background = colour != null,
        .color_fill = if (colour) |c| .{ .color = .{ .r = c.r, .g = c.g, .b = c.b, .a = c.a } } else null,
    });
    swatch.deinit();
    var buf: [7]u8 = undefined;
    const text: []const u8 = if (colour) |c| c.format(&buf) else "";
    var te = fitted.entry(@src(), .{ .text_initial = text }, .{ .expand = .horizontal, .font = .theme(.mono), .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer te.deinit();
    const C = struct {
        colour: ?layout.art.Color,
        allow_none: bool,
        fn read(f: @This(), offered: []const u8) accepted.Reading(?layout.art.Color) {
            const typed = std.mem.trim(u8, offered, " ");
            if (typed.len == 0) return if (f.allow_none and f.colour != null) .{ .value = null } else .{ .no = accepted.nonEmpty("").? };
            const c = layout.art.Color.parse(typed) orelse return .{ .no = "That is not a color: #rrggbb. " };
            return if (f.colour != null and std.meta.eql(c, f.colour.?)) .same else .{ .value = c };
        }
    };
    return accepted.take(?layout.art.Color, te, text, C{ .colour = colour, .allow_none = allow_none }, C.read);
}

/// What a colour field was given: a value typed (`#rrggbb`, `rgb()`), or
/// a colour's name (the document's, or a catalogue's: the CSS names).
const ColourPick = union(enum) { value: layout.art.Color, name: []const u8 };

/// A pen's or fill style's colour: its swatch, then the name of the
/// document colour it takes (and the catalogue that colour comes from),
/// or its value. A name or a value may be typed; names are matched
/// loosely ("Steel Blue"). Null until a different one is accepted.
pub fn namedColourEntry(name: []const u8, colour: layout.art.Color, ref: layout.model.ObjectId, n: usize) ?ColourPick {
    const m = &doc.state.model;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    app.prop_plain = true;
    app.propName(name);
    const dc_early: ?layout.model.DocColour = if (m.colourIndex(ref)) |i| m.colours.items[i].* else null;
    const shown: dvui.Color = if (dc_early) |c| screenColour(c.value) else display.fix(dvui.Color{ .r = colour.r, .g = colour.g, .b = colour.b });
    // The swatch: a click opens the colours to choose from.
    {
        const tag = app.uniqueTag("colour.choose");
        app.recordDrawn(tag, @intCast(n));
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .id_extra = title_bar.nameId(name, @intCast(n)), .tag = tag, .gravity_y = 0.5, .margin = .{ .w = 6 }, .padding = .all(2), .border = .all(1) });
        bw.processEvents();
        bw.drawBackground();
        _ = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 18, .h = 14 }, .background = true, .color_fill = .{ .color = shown }, .id_extra = title_bar.nameId(name, @intCast(n)) }).deinit();
        if (colour_pop_for == n) colour_pop_from = bw.data().rectScale().r.toNatural();
        if (bw.clicked()) app.pushButtonEvent(tag, @intCast(n));
        bw.deinit();
    }
    if (colour_pop_for == n) colourPopup();
    if (colour_pop_pick) |p| if (p.n == n) {
        colour_pop_pick = null;
        return .{ .name = colour_pop_name[0..p.len] };
    };
    var buf: [7]u8 = undefined;
    const dc: ?layout.model.DocColour = if (m.colourIndex(ref)) |i| m.colours.items[i].* else null;
    const text: []const u8 = if (dc) |c| doc.state.model.nameOf(c) else colour.format(&buf);
    var te = fitted.entry(@src(), .{ .text_initial = text }, .{ .expand = .horizontal, .font = if (dc != null) null else .theme(.mono), .id_extra = title_bar.nameId(name, @intCast(n)) });
    const offered = accepted.takeText(te, text);
    te.deinit();
    if (dc) |c| if (c.linked()) {
        const from = if (m.sheetIndex(refId(c.sheet))) |si| m.sheets.items[si].name else "a removed sheet";
        dvui.labelNoFmt(@src(), from, .{}, .{ .gravity_y = 0.5, .font = words.font(.fine), .color_text = .{ .color = words.ink(.quiet) }, .margin = .{ .x = 6 }, .id_extra = title_bar.nameId(name, @intCast(n)) });
    };
    const typed = std.mem.trim(u8, offered orelse return null, " ");
    if (typed.len == 0 or std.mem.eql(u8, typed, text)) return null;
    if (layout.colour.parse(typed)) |v| {
        const c = v.toSrgb();
        if (dc == null and std.meta.eql(c, colour)) return null;
        return .{ .value = c };
    }
    return .{ .name = typed };
}

/// The colour field whose colours are shown to choose from (its `n`),
/// where its swatch is, and what was chosen (a name, for that field).
pub var colour_pop_for: ?usize = null;

pub var colour_pop_new = false;

var colour_pop_from: dvui.Rect.Natural = .{};

pub var colour_pop_filter: [64]u8 = @splat(0);

var colour_pop_name: [128]u8 = undefined;

var colour_pop_pick: ?struct { n: usize, len: usize } = null;

fn colourPopClosed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    colour_pop_for = null;
}

/// The built-in colour catalogues, read once.
var colour_catalogues: ?[]layout.datasheets.Parsed = null;

var colour_catalogue_names: [8][]const u8 = undefined;

fn builtinCatalogues() []layout.datasheets.Parsed {
    if (colour_catalogues) |c| return c;
    var list: std.ArrayList(layout.datasheets.Parsed) = .empty;
    for (layout.datasheets.builtins) |b| {
        if (!b.colours or list.items.len == colour_catalogue_names.len) continue;
        const p = layout.datasheets.parse(doc.state.gpa, b.csv) catch continue;
        colour_catalogue_names[list.items.len] = b.name;
        list.append(doc.state.gpa, p) catch break;
    }
    colour_catalogues = list.items;
    return list.items;
}

/// Whether colour name `name` holds `filter`, both compared as names are
/// (case, spaces and hyphens aside).
fn colourNameMatches(name: []const u8, filter: []const u8) bool {
    var fb: [64]u8 = undefined;
    const f = layout.colour.normalName(filter, &fb);
    if (f.len == 0) return true;
    var nb: [128]u8 = undefined;
    return std.mem.indexOf(u8, layout.colour.normalName(name, &nb), f) != null;
}

/// A colour as the screen shows it, in its own space: sRGB through the
/// screen's profile; Lab (blueprint "Named colours", stage 4) from XYZ
/// straight to the screen's primaries, so a wide-gamut screen shows what
/// sRGB cannot. Not lit by the canvas theme: swatches in the interface.
pub fn screenColour(v: layout.colour.Value) dvui.Color {
    return switch (v) {
        .srgb => |c| display.fix(dvui.Color{ .r = c.r, .g = c.g, .b = c.b }),
        .lab => |l| display.fixXyz(dvui.Color, layout.colour.labToXyz(l)),
    };
}

/// One choice in the colour pop-up: its swatch and name; true when
/// clicked.
fn colourChoice(name: []const u8, v: layout.colour.Value, k: usize) bool {
    const tag = app.listTag("colour.choices", name);
    app.recordDrawn(tag, @intCast(k));
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(k)), .tag = tag, .margin = .all(1), .padding = .{ .x = 6, .w = 6, .y = 2, .h = 2 } });
    bw.processEvents();
    bw.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        _ = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 22, .h = 14 }, .gravity_y = 0.5, .background = true, .border = .all(1), .color_border = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.3) }, .color_fill = .{ .color = screenColour(v) }, .margin = .{ .w = 8 } }).deinit();
        dvui.labelNoFmt(@src(), name, .{}, .{ .gravity_y = 0.5, .padding = .all(0) });
    }
    const clicked = bw.clicked();
    bw.deinit();
    return clicked;
}

fn colourHeading(text: []const u8, k: usize) void {
    dvui.labelNoFmt(@src(), i18n.text(text), .{}, .{ .id_extra = title_bar.nameId(text, @intCast(k)), .font = words.font(.small), .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(chrome.quiet()) }, .margin = .{ .x = 4, .y = 6 } });
}

/// The colours a colour field may take (the owner, 2026-11-29: a palette
/// and a search): a filter, then the document's colours, then each
/// catalogue's names (the document's colour sheets, then the built-ins it
/// has not copied), those the filter matches; Enter takes the first.
fn colourPopup() void {
    const n = colour_pop_for orelse return;
    const m = &doc.state.model;
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = @ptrCast(&colour_pop_for), .close = colourPopClosed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = colour_pop_from, .style = .popup }, .{ .min_size_content = .{ .w = 260 } });
    defer fm.deinit();
    const filter_tag = app.uniqueTag("colour.filter");
    app.checkElement(filter_tag, .field, "Find a color");
    var te = fitted.entry(@src(), .{ .text = .{ .buffer = &colour_pop_filter }, .placeholder = i18n.text("Find a color: a name, or part of one") }, .{ .expand = .horizontal, .tag = filter_tag });
    if (colour_pop_new) {
        dvui.focusSubwindow(fm.data().id, null);
        dvui.focusWidget(te.data().id, fm.data().id, null);
        colour_pop_new = false;
    }
    const filter = std.mem.trim(u8, te.textGet(), " ");
    const enter = te.enter_pressed;
    te.deinit();
    var scroll = dvui.scrollArea(@src(), .{}, .{ .max_size_content = .{ .w = 320, .h = 380 }, .expand = .horizontal });
    defer scroll.deinit();
    var chosen: ?[]const u8 = null;
    var first: ?[]const u8 = null;
    var k: usize = 0;
    const most = 200;
    // The document's colours.
    var any = false;
    for (m.colours.items) |c| {
        if (!colourNameMatches(doc.state.model.nameOf(c), filter)) continue;
        if (!any) colourHeading("This document", 9000);
        any = true;
        if (first == null) first = doc.state.model.nameOf(c);
        if (colourChoice(doc.state.model.nameOf(c), c.value, k)) chosen = doc.state.model.nameOf(c);
        k += 1;
    }
    // The catalogues: the document's colour sheets, then the built-ins.
    const ar = dvui.currentWindow().arena();
    for (m.sheets.items, 0..) |sh, si| {
        const col = for (0..sh.gridCols()) |ci| {
            if (sh.measure(ci).kind == .colour) break ci;
        } else continue;
        var headed = false;
        for (0..sh.gridRows()) |ri| {
            if (k >= most) break;
            const name = sh.rowName(ri);
            if (!colourNameMatches(name, filter)) continue;
            const v = layout.colour.parse(sh.gridCell(ri, col)) orelse continue;
            if (m.colourNamedHere(name) != null) continue;
            if (!headed) colourHeading(sh.name, 9100 + si);
            headed = true;
            if (first == null) first = name;
            if (colourChoice(name, v, k)) chosen = name;
            k += 1;
        }
    }
    for (builtinCatalogues(), 0..) |p, bi| {
        const there = for (m.sheets.items) |sh| {
            if (std.mem.eql(u8, sh.name, colour_catalogue_names[bi]) and sh.builtin.len > 0) break true;
        } else false;
        if (there) continue;
        var headed = false;
        for (p.rows) |r| {
            if (k >= most) break;
            if (!colourNameMatches(r[0], filter)) continue;
            const v = layout.colour.parse(r[1]) orelse continue;
            if (!headed) colourHeading(std.fmt.allocPrint(ar, "{s} (built in)", .{colour_catalogue_names[bi]}) catch colour_catalogue_names[bi], 9200 + bi);
            headed = true;
            if (first == null) first = r[0];
            if (colourChoice(r[0], v, k)) chosen = r[0];
            k += 1;
        }
    }
    if (k == 0) colourHeading("No color has that name. Type #rrggbb in the field for a value.", 9300);
    if (chosen == null and enter) chosen = first;
    if (chosen) |name| {
        const len = @min(name.len, colour_pop_name.len);
        @memcpy(colour_pop_name[0..len], name[0..len]);
        colour_pop_pick = .{ .n = n, .len = len };
        colour_pop_for = null;
        @memset(&colour_pop_filter, 0);
        fm.close();
        redraw.ask();
    }
}
