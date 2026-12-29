const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const refId = layout.model.refId;
const skl = layout.model.sketch_;
const construction_style = @import("../canvas/construction.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ribbon_pane = @import("../ribbon_pane.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const app = @import("../main.zig");
const prompts = @import("../prompts.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_transform = @import("../canvas/transform.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const builtin = @import("builtin");
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const style_props = @import("../style_props.zig");
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;
const canvas_theme = @import("../canvas/theme.zig");
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const sketch_tools = @import("tools.zig");
const ui_labels = @import("../labels.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const title_bar = @import("../title_bar.zig");
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const tools = @import("graven_tools");
const sketch_session = @import("session.zig");
const colours = @import("colours.zig");
const sketch_ribbon = @import("ribbon.zig");
const sketch_draw = @import("draw.zig");
const sketch_guides = @import("guides.zig");
const sketch_place = @import("place.zig");
const sketch_annotate = @import("annotate.zig");
const sketch_select = @import("select.zig");
const sketch_ink = @import("ink.zig");
const sketch_paths = @import("paths.zig");
const sketch_external = @import("external.zig");
const sketch_on_canvas = @import("on_canvas.zig");
const canvas_images = @import("../canvas/images.zig");
const figure_tol = layout.model.figure_tolerance;

/// Ink in sketch-mode Properties: inking the selection, and the stroke
/// style it takes (chosen, its width, a new one).
pub fn sketchInkProperties() void {
    const saved_group = app.pushGroup("ink");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Ink"}, 8195);
    var buf: [256]skl.GeomId = undefined;
    _ = &buf;
    const m = &doc.state.model;
    if (m.stroke_styles.items.len > 0) {
        const ar = dvui.currentWindow().arena();
        const names = ar.alloc([]const u8, m.stroke_styles.items.len) catch return;
        for (m.stroke_styles.items, 0..) |st, i| names[i] = doc.state.model.nameOf(st);
        const cur = m.currentStroke().?;
        var choice: usize = m.strokeStyleIndex(cur) orelse 0;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8196 });
            defer row.deinit();
            app.propName("Stroke style");
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 8196 })) app.actV(.setCurrentStroke, .{m.stroke_styles.items[choice].id});
        }
        strokeStyleFields(choice);
    } else app.propText("Pen", "{s}", .{"0.3 mm black, made with the first ink"}, 8196);
    app.keyButton(@src(), "new-stroke-style", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// Stroke style `i`'s settings (width, colour, cap, join, dashes), each
/// change an edit of the style: shared by the sketch's Ink properties and
/// Settings › Styles.
pub fn strokeStyleFields(si: usize) void {
    const m = &doc.state.model;
    if (si >= m.stroke_styles.items.len) return;
    const st = m.stroke_styles.items[si].*;
    if (canvas_grids.measureProp("Width, mm", st.stroke.width, 0.01, 100, 8197)) |w| {
        var next = st.stroke;
        next.width = w;
        _ = app.actM(app.mergeKey(.{ "stroke-width", st.id }), .setStrokeStyle, .{ st.id, doc.state.model.nameOf(st), next }) catch {};
    }
    if (style_props.namedColourEntry("Color", st.stroke.color, refId(st.colour), 8200)) |cp| switch (cp) {
        .value => |c| {
            var next = st.stroke;
            next.color = c;
            app.actV(.setStrokeStyle, .{ st.id, doc.state.model.nameOf(st), next });
        },
        .name => |nm| _ = app.act(.setStrokeColourByName, .{ st.id, nm }) catch app.tell(i18n.allocPrint(dvui.currentWindow().arena(), "No color is named \u{201c}{s}\u{201d}: try a CSS name (steelblue, gold) or #rrggbb. ", .{nm}) catch "No color of that name. "),
    };
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8201 });
        defer row.deinit();
        app.propName("Cap");
        const caps = [_][]const u8{ "Butt", "Round", "Square" };
        var cap: usize = @backingInt(st.stroke.cap);
        if (app.tdropdown(@src(), &caps, .{ .choice = &cap }, .{}, .{ .expand = .horizontal, .id_extra = 8201 })) {
            var next = st.stroke;
            next.cap = @fromBackingInt(@intCast(cap));
            // A preset's dashes stay that preset (its lengths for the
            // new caps, which reach past a dash's ends or don't).
            if (dashPreset(st.stroke)) |d| if (d > 0) {
                const want = if (next.cap != .butt) dash_presets[d].capped else dash_presets[d].butt;
                const dash = dvui.currentWindow().arena().alloc(f64, want.len) catch return;
                for (want, dash) |x, *o| o.* = x * layout.model.measure.mmOf(next.width);
                next.dash = dash;
            };
            app.actV(.setStrokeStyle, .{ st.id, doc.state.model.nameOf(st), next });
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8202 });
        defer row.deinit();
        app.propName("Join");
        const joins = [_][]const u8{ "Miter", "Round", "Bevel" };
        var join: usize = @backingInt(st.stroke.join);
        if (app.tdropdown(@src(), &joins, .{ .choice = &join }, .{}, .{ .expand = .horizontal, .id_extra = 8202 })) {
            var next = st.stroke;
            next.join = @fromBackingInt(@intCast(join));
            app.actV(.setStrokeStyle, .{ st.id, doc.state.model.nameOf(st), next });
        }
    }
    strokeDashProps(st);
}

/// Fill style `i`'s settings (pattern, colour, what it means on a board),
/// each change an edit of the style: shared by the sketch's Fill
/// properties and Settings › Styles.
pub fn fillStyleFields(fi: usize) void {
    const m = &doc.state.model;
    if (fi >= m.fill_styles.items.len) return;
    const ar = dvui.currentWindow().arena();
    const st = m.fill_styles.items[fi].*;
    var next = st;
    var changed = false;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8183 });
        defer row.deinit();
        app.propName("Pattern");
        const kinds = [_][]const u8{ "Solid", "Hatch", "Image" };
        var k: usize = @backingInt(std.meta.activeTag(st.pattern));
        if (app.tdropdown(@src(), &kinds, .{ .choice = &k }, .{}, .{ .expand = .horizontal, .id_extra = 8183 })) {
            if (k == 2) {
                // The document's first image, or one asked for.
                if (m.image_files.items.len == 0) {
                    prompts.askForImage(st.id);
                } else {
                    next.pattern = .{ .image = .{ .image = layout.space_list.refTo(layout.model.ImageFile, m.image_files.items[0]) } };
                    changed = true;
                }
            } else {
                next.pattern = if (k == 0) .solid else .{ .hatch = .{} };
                changed = true;
            }
        }
    }
    if (style_props.namedColourEntry("Color", st.color, refId(st.colour), 8188)) |cp| switch (cp) {
        .value => |c| {
            next.color = c;
            changed = true;
        },
        .name => |nm| _ = app.act(.setFillColourByName, .{ st.id, nm }) catch app.tell(i18n.allocPrint(dvui.currentWindow().arena(), "No color is named \u{201c}{s}\u{201d}: try a CSS name (steelblue, gold) or #rrggbb. ", .{nm}) catch "No color of that name. "),
    };
    switch (st.pattern) {
        .solid => {},
        .hatch => |h| {
            var nh = h;
            if (canvas_grids.measureProp("Angle, °", h.angle, -360, 360, 8184)) |v| {
                nh.angle = v;
                changed = true;
            }
            if (canvas_grids.measureProp("Spacing, mm", h.spacing, 0.05, 100, 8185)) |v| {
                nh.spacing = v;
                changed = true;
            }
            if (canvas_grids.measureProp("Line width, mm", h.width, 0.01, 100, 8186)) |v| {
                nh.width = v;
                changed = true;
            }
            if (changed and std.meta.activeTag(next.pattern) == .hatch) next.pattern = .{ .hatch = nh };
        },
        .image => |im| {
            var ni = im;
            const inames = ar.alloc([]const u8, m.image_files.items.len) catch return;
            for (m.image_files.items, 0..) |f, i| inames[i] = f.name;
            var ic: usize = m.imageFileIndex(refId(im.image)) orelse 0;
            {
                var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8190 });
                defer row.deinit();
                app.propName("Image");
                if (inames.len > 0 and app.tdropdown(@src(), inames, .{ .choice = &ic }, .{}, .{ .expand = .horizontal, .id_extra = 8190 })) {
                    ni.image = layout.space_list.refTo(layout.model.ImageFile, m.image_files.items[ic]);
                    changed = true;
                }
            }
            if (canvas_grids.measureProp("Bleed, mm", im.bleed, 0, 50, 8191)) |v| {
                ni.bleed = v;
                changed = true;
            }
            if (canvas_grids.numberProp("Scale", im.scale, 0.05, 50, 8192)) |v| {
                ni.scale = v;
                changed = true;
            }
            if (canvas_grids.measureProp("Turn, °", im.turn, -360, 360, 8193)) |v| {
                ni.turn = v;
                changed = true;
            }
            if (changed and std.meta.activeTag(next.pattern) == .image) next.pattern = .{ .image = ni };
            app.keyButton(@src(), "import-image", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        },
    }
    // On a piece, its colour from a prototype's colour slot.
    {
        var slots: std.ArrayList([]const u8) = .empty;
        slots.append(ar, "its own") catch return;
        for (m.prototypes.items) |pr| for (pr.colours) |sl| {
            const dup = for (slots.items) |x| {
                if (std.mem.eql(u8, x, sl.name)) break true;
            } else false;
            if (!dup) slots.append(ar, sl.name) catch return;
        };
        if (st.slot.len > 0) {
            const there = for (slots.items) |x| {
                if (std.mem.eql(u8, x, st.slot)) break true;
            } else false;
            if (!there) slots.append(ar, st.slot) catch return;
        }
        var from_slot: usize = 0;
        for (slots.items, 0..) |x, i| if (i > 0 and std.mem.eql(u8, x, st.slot)) {
            from_slot = i;
        };
        if (slots.items.len > 1) {
            const was = from_slot;
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8194 });
            defer row.deinit();
            app.propName(app.asElement("fill.colour-from"));
            if (app.tdropdown(@src(), slots.items, .{ .choice = &from_slot }, .{}, .{ .expand = .horizontal, .id_extra = 8194 })) if (from_slot != was) {
                next.slot = if (from_slot == 0) "" else slots.items[from_slot];
                changed = true;
            };
        }
    }
    // A cutout's holes on a board: plated with a copper ring, or not.
    if (st.cutout) {
        const Mf = layout.model.manufacture;
        const shown = [_][]const u8{ "not plated", "plated (copper ring)" };
        var fc: usize = if (std.mem.eql(u8, st.finish, Mf.pcb_plated)) 1 else 0;
        const was = fc;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8196 });
        defer row.deinit();
        app.propName(app.asElement("fill.holes-on-a-board"));
        if (app.tdropdown(@src(), &shown, .{ .choice = &fc }, .{}, .{ .expand = .horizontal, .id_extra = 8196 })) if (fc != was) {
            next.finish = if (fc == 1) Mf.pcb_plated else "";
            changed = true;
        };
    }
    // What a board makes where it fills (a PCB's mask-free areas).
    if (!st.cutout) {
        const Mf = layout.model.manufacture;
        const finishes = [_][]const u8{ "", Mf.pcb_silkscreen, Mf.pcb_exposed_copper, Mf.pcb_bare_board, Mf.pcb_copper_under_mask };
        const shown = [_][]const u8{ "as its layer says", "silkscreen", "exposed copper (no mask)", "bare board (no mask)", "copper under mask" };
        var fc: usize = 0;
        for (finishes, 0..) |f, i| if (std.mem.eql(u8, f, st.finish)) {
            fc = i;
        };
        const was = fc;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8195 });
        defer row.deinit();
        app.propName(app.asElement("fill.on-a-board"));
        if (app.tdropdown(@src(), &shown, .{ .choice = &fc }, .{}, .{ .expand = .horizontal, .id_extra = 8195 })) if (fc != was) {
            next.finish = finishes[fc];
            changed = true;
        };
    }
    var cut = st.cutout;
    if (app.tcheckbox(@src(), &cut, "Means a cutout", .{ .id_extra = 8187 })) {
        next.cutout = cut;
        changed = true;
    }
    if (changed) _ = app.actM(app.mergeKey(.{ "fill-style", st.id }), .setFillStyle, .{ st.id, next }) catch {
        app.tell("A hatch's lines must be narrower than their spacing. ");
    };
}

/// The dash presets, as multiples of the pen's width (on, off, …), for
/// round or square caps (which reach half a width past each dash's ends)
/// and for butt caps.
const dash_presets = [_]struct { name: []const u8, capped: []const f64, butt: []const f64 }{
    .{ .name = "Solid", .capped = &.{}, .butt = &.{} },
    .{ .name = "Dashed", .capped = &.{ 3, 3 }, .butt = &.{ 4, 2 } },
    .{ .name = "Dotted", .capped = &.{ 0, 2.5 }, .butt = &.{ 1, 1.5 } },
    .{ .name = "Dash-dot", .capped = &.{ 4, 2.5, 0, 2.5 }, .butt = &.{ 5, 1.5, 1, 1.5 } },
};

/// Which of `dash_presets` a stroke's dashes are, for its width and caps.
fn dashPreset(stroke: layout.figure.Stroke) ?usize {
    const capped = stroke.cap != .butt;
    for (dash_presets, 0..) |d, i| {
        const want = if (capped) d.capped else d.butt;
        if (want.len != stroke.dash.len) continue;
        var same = true;
        for (want, stroke.dash) |x, y| if (@abs(x * layout.model.measure.mmOf(stroke.width) - y) > 1e-6) {
            same = false;
        };
        if (same) return i;
    }
    return null;
}

/// A stroke style's dashes: a preset (scaled to its width), or the
/// pattern typed in mm ("2 1"; "solid" for none).
fn strokeDashProps(st: layout.model.StrokeStyle) void {
    const ar = dvui.currentWindow().arena();
    const w = st.stroke.width;
    const capped = st.stroke.cap != .butt;
    var names: [dash_presets.len + 1][]const u8 = undefined;
    for (dash_presets, 0..) |d, i| names[i] = d.name;
    names[dash_presets.len] = "Custom";
    var choice: usize = dashPreset(st.stroke) orelse dash_presets.len;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8198 });
        defer row.deinit();
        app.propName("Dashes");
        const shown = if (choice == dash_presets.len) names[0..] else names[0..dash_presets.len];
        if (app.tdropdown(@src(), shown, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 8198 })) if (choice < dash_presets.len) {
            const want = if (capped) dash_presets[choice].capped else dash_presets[choice].butt;
            const dash = ar.alloc(f64, want.len) catch return;
            for (want, dash) |x, *o| o.* = x * layout.model.measure.mmOf(w);
            var next = st.stroke;
            next.dash = dash;
            app.actV(.setStrokeStyle, .{ st.id, doc.state.model.nameOf(st), next });
        };
    }
    var text: std.ArrayList(u8) = .empty;
    if (st.stroke.dash.len == 0) text.appendSlice(ar, "solid") catch {};
    for (st.stroke.dash, 0..) |d, i| text.print(ar, "{s}{d}", .{ if (i > 0) " " else "", @round(d * 1000) / 1000 }) catch {};
    if (app.textProp("Dash pattern, mm", text.items, 8199)) |v| {
        var dash: std.ArrayList(f64) = .empty;
        var it = std.mem.tokenizeAny(u8, v, " ,");
        while (it.next()) |tok| {
            if (std.ascii.eqlIgnoreCase(tok, "solid")) continue;
            const x = std.fmt.parseFloat(f64, tok) catch {
                app.tell("Dashes: lengths in mm, on and off in turn (2 1), or solid. ");
                return;
            };
            dash.append(ar, x) catch return;
        }
        var next = st.stroke;
        next.dash = dash.items;
        app.actV(.setStrokeStyle, .{ st.id, doc.state.model.nameOf(st), next });
    }
}

/// Fill in sketch-mode Properties: filling the selection, the fill style
/// it takes (chosen, its pattern, angle, spacing, line width, what it
/// means), whether enclosed paths are filled, a new style.
pub fn sketchFillProperties() void {
    const saved_group = app.pushGroup("fill");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Fill"}, 8180);
    var buf: [256]skl.pieces.Found = undefined;
    const gs = sketch_ink.skFound(&buf);
    // The selection's own fill's setting, when it has one; else the one
    // new fills take.
    const own: ?usize = if (gs.len > 0) sketch_ink.skFillOf(gs) else null;
    if (own) |k| {
        const r = doc.sketch_edit.?;
        const fi = doc.state.model.sketchFigure(doc.state.model.sketches.items[r.sketch].id).?;
        var on = sketch_session.skMarks(fi).fills[k].enclosed;
        if (app.tcheckbox(@src(), &on, "Fill enclosed paths", .{ .id_extra = 8181 })) {
            sketch_ink.fill_enclosed = on;
            app.actV(.fillPiecesDraft, .{ r.sketch, gs, on, true });
        }
    } else _ = app.tcheckbox(@src(), &sketch_ink.fill_enclosed, "Fill enclosed paths", .{ .id_extra = 8181 });
    const m = &doc.state.model;
    if (m.fill_styles.items.len == 0) {
        app.propText("Style", "{s}", .{"Hatch 45°, made with the first fill"}, 8182);
    } else {
        const ar = dvui.currentWindow().arena();
        const names = ar.alloc([]const u8, m.fill_styles.items.len) catch return;
        for (m.fill_styles.items, 0..) |st, i| names[i] = doc.state.model.nameOf(st);
        var choice: usize = m.fillStyleIndex(m.currentFill().?) orelse 0;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8182 });
            defer row.deinit();
            app.propName("Fill style");
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 8182 })) app.actV(.setCurrentFill, .{m.fill_styles.items[choice].id});
        }
        fillStyleFields(choice);
    }
    app.keyButton(@src(), "new-fill-style", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// Properties of what is chosen along paths: the selected curves'
/// length, and a divided path's (its length, parts, part length, every
/// how many a longer mark; Remove marks).
pub fn skPathProperties(it: sketch_session.SkPlace) void {
    const s = it.sketch;
    if (sketch_paths.skSelectedWire(s)) |wi| {
        const saved_group = app.pushGroup("wire");
        defer app.popGroup(saved_group);
        const ar = dvui.currentWindow().arena();
        const w = s.wires.items[wi];
        app.heading("{s}", .{"Divided path"}, 8401);
        const len = skl.wires.length(s, ar, w.pieces.items) catch 0;
        app.propText("Length", "{d:.3} {s}", .{ len * app.lenPerMm(), app.lenSymbol() }, 8402);
        if (canvas_grids.numberProp("Parts", @floatFromInt(w.count), 1, @floatFromInt(skl.wires.max_count), 8403)) |v| {
            const n: u32 = @intFromFloat(@round(v));
            sketch_paths.sk_wire_parts = n;
            _ = sketch_session.skEdit(.{ .wire_count = .{ .w = wi, .count = n, .major = w.major, .offset = w.offset } });
        }
        if (len > 0) if (canvas_grids.numberProp("Part length, mm", len / @as(f64, @floatFromInt(@max(w.count, 1))), 1e-3, len, 8404)) |v| {
            // As near that part length as whole parts come.
            const n: u32 = @intFromFloat(std.math.clamp(@round(len / v), 1, @as(f64, @floatFromInt(skl.wires.max_count))));
            sketch_paths.sk_wire_parts = n;
            _ = sketch_session.skEdit(.{ .wire_count = .{ .w = wi, .count = n, .major = w.major, .offset = w.offset } });
        };
        if (canvas_grids.numberProp("Longer every", @floatFromInt(w.major), 0, @floatFromInt(skl.wires.max_count), 8405)) |v| {
            _ = sketch_session.skEdit(.{ .wire_count = .{ .w = wi, .count = w.count, .major = @intFromFloat(@round(v)), .offset = w.offset } });
        }
        if (canvas_grids.numberProp("Offset, mm", w.offset, -len, len, 8407)) |v| {
            _ = sketch_session.skEdit(.{ .wire_count = .{ .w = wi, .count = w.count, .major = w.major, .offset = v } });
        }
        if (sketch_paths.skWireLength(s, wi)) |ci| {
            var tb: [96]u8 = undefined;
            app.propText("Held", "{s}", .{sketch_annotate.skConstraintText(&tb, s.constraints.items[ci])}, 8408);
        }
        app.keyButton(@src(), "hold-length", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        if (w.count > 0) app.keyButton(@src(), "hold-part-length", 0, .{ .expand = .horizontal });
        app.keyButton(@src(), "remove-marks", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        return;
    }
    const len = sketch_paths.skSelectionLength(s) orelse return;
    const saved_group = app.pushGroup("path");
    defer app.popGroup(saved_group);
    app.propText("Path length", "{d:.3} {s}", .{ len * app.lenPerMm(), app.lenSymbol() }, 8406);
    app.keyButton(@src(), "hold-length", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
}

/// The sketch being edited as it is shown, a tool's trial with it: its
/// readout and its constraints.
pub fn sketchModeProperties() void {
    const saved_group = app.pushGroup("sketch-mode");
    defer app.popGroup(saved_group);
    const it = sketch_session.skShown() orelse return;
    app.propText("Sketch", "{s}", .{it.name}, 1);
    if (sketch_session.skShownAnalysis()) |x| {
        if (x.fully_constrained) app.propText("State", "{s}", .{"fully constrained"}, 2) else app.propText("Freedom", "{d} left", .{x.dof}, 2);
        if (x.conflicting.len > 0) app.propText("Conflicts", "{d}", .{x.conflicting.len}, 3);
        if (x.redundant.len > 0) app.propText("Redundant", "{d}", .{x.redundant.len}, 4);
    }
    if (app.skSelectedConnection(it)) |ci| app.connectionProperties(doc.sketch_edit.?.sketch, ci);
    if (app.skSelectedObject(it)) |obj| app.objectProperties(it, obj);
    sketch_guides.properties(it);
    skPathProperties(it);
    sketchInkProperties();
    sketchFillProperties();
    skAsDrawnProperties(it);
    skAutoProperties();
    sketch_external.skExternalProperties();
    skConstraintList(it);
    sketchPhysicalWhen(it);
    sketchParameters(it);
}

/// "As you draw", while any of it is on: the parallels' distance, number
/// and side, how many times round, and what they are about.
fn skAsDrawnProperties(it: sketch_session.SkPlace) void {
    const w = &sketch_tools.as_drawn;
    if (!w.any()) return;
    const saved_group = app.pushGroup("as-you-draw");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"As you draw"}, 8330);
    if (w.offset) {
        app.next_element = "as-you-draw.distance";
        if (canvas_grids.numberProp(comptime elements.get("as-you-draw.distance").label, w.distance, 0.001, 10_000, 8331)) |v| w.distance = v;
        app.next_element = "as-you-draw.copies";
        if (canvas_grids.numberProp(comptime elements.get("as-you-draw.copies").label, @floatFromInt(sketch_tools.options.parallels), 1, skl.offset.max_copies, 8332)) |v| sketch_tools.options.parallels = @intFromFloat(@round(v));
        _ = app.tcheckbox(@src(), &w.both, "On both sides", .{ .id_extra = 8333 });
        if (!w.both) _ = app.tcheckbox(@src(), &w.other_side, "On the other side (outside)", .{ .id_extra = 8334 });
    }
    if (w.radial) {
        app.next_element = "as-you-draw.times-round";
        if (canvas_grids.numberProp(comptime elements.get("as-you-draw.times-round").label, @floatFromInt(sketch_tools.options.around), 2, skl.symmetry.max_copies, 8335)) |v| sketch_tools.options.around = @intFromFloat(@round(v));
        app.propText("Centre", "{s}", .{if (w.about(it.sketch).geom == 0) "the origin" else "the point lit"}, 8336);
    }
    if (w.mirror) app.propText("Axis", "{s}", .{if (w.axis(it.sketch) == 2) "the upright axis" else "the line lit"}, 8337);
    if (w.mirror or w.radial) app.keyButton(@src(), "use-selected", 0, .{ .id_extra = 8338, .margin = .{ .y = 6 } });
}

/// The auto-constraint modes (`SkAuto`), for every sketch.
fn skAutoProperties() void {
    const saved_group = app.pushGroup("auto-constraints");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Auto constraints"}, 8301);
    const how = [_][]const u8{ "Off", "Offered", "Applied" };
    inline for (.{ "join", "on_curve", "level", "relate" }, .{ "Join to points", "Hold on curves", "Level lines", "Relate to lines" }, 0..) |field, label, i| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i, .margin = .{ .y = 3 } });
        defer row.deinit();
        app.tagParent(label);
        dvui.labelNoFmt(@src(), i18n.text(label), .{}, .{ .gravity_y = 0.5, .min_size_content = .{ .w = 110 } });
        const value = &@field(sketch_place.sk_auto, field);
        var k: usize = @backingInt(value.*);
        if (app.tdropdown(@src(), &how, .{ .choice = &k }, .{}, .{ .expand = .horizontal })) value.* = @fromBackingInt(@as(u2, @intCast(k)));
    }
    if (sketch_place.sk_auto.level != .off or sketch_place.sk_auto.relate != .off) if (canvas_grids.numberProp("Within slope, %", sketch_place.sk_auto.level_pct, 0, 50, 8305)) |v| {
        sketch_place.sk_auto.level_pct = @floatCast(v);
    };
}

var sk_flash_sel: usize = 0;

/// The constraints of the selected geometry (all of them when nothing is
/// selected), one a line: its kind's icon (choosing the constraint), then
/// a button for each primitive it names, its icon the primitive's kind
/// (showing it on the canvas), a dimension's value, drive or reference,
/// and remove.
fn skConstraintList(it: sketch_session.SkPlace) void {
    const s = it.sketch;
    // The selected geometry.
    var picked: [32]skl.GeomId = undefined;
    var np: usize = 0;
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |c| c,
            .point => |r| r.geom,
            .constraint => continue,
            .piece => |f| f.geom,
            .crossing, .wire => continue,
        };
        if (np < picked.len) {
            picked[np] = g;
            np += 1;
        }
    }
    // A highlight lasts while the selection it was made for does.
    if (doc.sk_flash != null and sk_flash_sel != selHash()) doc.sk_flash = null;
    if (np == 0) app.heading("{s}", .{"Constraints"}, 8200) else app.heading("Constraints of the selection", .{}, 8200);
    const an = sketch_session.skShownAnalysis();
    var shown: usize = 0;
    for (s.constraints.items, 0..) |c, ci| {
        if (np > 0) {
            var hit = false;
            for (picked[0..np]) |g| if (skl.refersTo(c, g)) {
                hit = true;
            };
            if (!hit) continue;
        }
        // External geometry's own joins: part of what it is, not a choice.
        if (sketch_draw.skExternalOwn(s, c)) continue;
        shown += 1;
        var flagged: ?dvui.Color = null;
        if (an) |x| {
            for (x.conflicting) |k| if (k == ci) {
                flagged = app.colors.overflow;
            };
            for (x.redundant) |k| if (k == ci) {
                flagged = app.colors.overflow.opacity(0.7);
            };
        }
        const sel = sketch_select.skSelected(.{ .constraint = @intCast(ci) });
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{
            .expand = .horizontal,
            .id_extra = ci,
            .margin = .{ .y = 1 },
            .background = sel or flagged != null,
            .color_fill = if (sel) .{ .color = dvui.themeGet().focus.opacity(0.3) } else if (flagged) |f| .{ .color = f.opacity(0.18) } else null,
            .corners = .all(4),
        });
        defer row.deinit();
        var tb: [96]u8 = undefined;
        const text = sketch_annotate.skConstraintText(&tb, c);
        const pad: dvui.Rect = .all(2);
        app.keyIcon(@src(), "constraint", icons.gravenAny(skConstraintIcon(c)) orelse dvui.entypo.link, @intCast(ci), .{ .id_extra = 0, .gravity_y = 0.5, .padding = pad, .min_size_content = .{ .w = 22, .h = 22 }, .label = .{ .text = text } });
        var rb: [4]skl.Ref = undefined;
        for (skl.refs(c, &rb), 0..) |r, k| {
            var nb: [64]u8 = undefined;
            const on = doc.sk_flash != null and std.meta.eql(doc.sk_flash.?, r);
            app.keyIcon(@src(), "constraint-object", icons.gravenAny(skRefIcon(s, r)) orelse dvui.entypo.dot_single, @intCast(ci * 4 + k), .{
                .id_extra = 1 + k,
                .gravity_y = 0.5,
                .padding = pad,
                .min_size_content = .{ .w = 22, .h = 22 },
                .label = .{ .text = skRefName(&nb, s, r) },
                .color_fill = if (on) .{ .color = colours.now.listed.opacity(0.45) } else null,
                .background = true,
                .border = if (on) .all(1) else null,
                .color_border = if (on) .{ .color = colours.now.listed } else null,
            });
        }
        // A dimension's value (in parentheses: reference only).
        if (sketch_annotate.skShownValue(c)) |v| {
            var vb: [48]u8 = undefined;
            const u = if (sketch_annotate.skIsAngle(c)) app.angSymbol() else app.lenSymbol();
            const vt = if (c.driving) std.fmt.bufPrint(&vb, "{d:.3}{s}", .{ @abs(v), u }) catch "" else std.fmt.bufPrint(&vb, "({d:.3}{s})", .{ @abs(v), u }) catch "";
            dvui.labelNoFmt(@src(), vt, .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 6 }, .color_text = if (flagged) |f| .{ .color = f } else null });
        }
        _ = dvui.spacer(@src(), .{ .expand = .horizontal });
        // A dimension constrains, or (in parentheses) only informs.
        if (c.isDimension()) {
            app.keyIcon(@src(), "lock-dimension", icons.gravenAny(if (c.driving) .con_locked else .con_unlocked) orelse dvui.entypo.lock, @intCast(ci), .{ .id_extra = 8, .gravity_y = 0.5, .padding = .all(2), .min_size_content = .{ .w = 20, .h = 20 }, .label = .{ .text = if (c.driving) "Constraining" else "Informational" } });
        }
        app.keyIcon(@src(), "remove-constraint", dvui.entypo.cross, @intCast(ci), .{ .gravity_y = 0.5 });
    }
    if (shown == 0) words.text(@src(), if (np == 0) "None yet." else "None on the selection.", .{}, .{ .font = words.font(.small), .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
}

/// A hash of the selection, to tell when it changed.
fn selHash() usize {
    return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(doc.sk_sel.items));
}

/// Choosing a constraint from its icon: selected; a dimension opens for
/// its value.
pub fn skPickConstraint(ci: skl.ConstraintId) void {
    const it = sketch_session.skItem() orelse return;
    if (ci >= it.sketch.constraints.items.len) return;
    const c = it.sketch.constraints.items[ci];
    // Keep the geometry the list is for selected; the constraint joins it.
    if (!sketch_select.skSelected(.{ .constraint = ci })) doc.sk_sel.append(doc.state.gpa, .{ .constraint = ci }) catch {};
    sk_flash_sel = selHash();
    if (sketch_annotate.skShownValue(c) != null) {
        const at = sketch_annotate.skDimAnchor(sketch_ribbon.canvasArea(), ci) orelse dvui.Point.Physical{ .x = 0, .y = 0 };
        doc.sk_dim = .{ .c = ci, .at = at };
    }
}

/// Showing (or no longer showing) one primitive a constraint names.
pub fn skFlashRef(arg: i32) void {
    const it = sketch_session.skItem() orelse return;
    const ci: usize = @intCast(@divTrunc(arg, 4));
    const k: usize = @intCast(@mod(arg, 4));
    if (ci >= it.sketch.constraints.items.len) return;
    var rb: [4]skl.Ref = undefined;
    const rs = skl.refs(it.sketch.constraints.items[ci], &rb);
    if (k >= rs.len) return;
    doc.sk_flash = if (doc.sk_flash != null and std.meta.eql(doc.sk_flash.?, rs[k])) null else rs[k];
    sk_flash_sel = selHash();
}

fn skConstraintIcon(c: skl.Constraint) icons.GIcon {
    return switch (c.kind) {
        .coincident => .con_coincident,
        .horizontal => .con_horizontal,
        .vertical => .con_vertical,
        .point_on => .con_on_object,
        .fixed => .con_locked,
        .distance => .con_distance,
        .distance_x => .con_distance_x,
        .distance_y => .con_distance_y,
        .line_distance => .con_line_distance,
        .radius => .con_radius,
        .diameter => .con_diameter,
        .angle => .con_angle,
        .parallel => .con_parallel,
        .perpendicular => .con_perpendicular,
        .tangent => .con_tangent,
        .equal => .con_equal,
        .equal_angle => .con_angle,
        .equal_distance => .con_equal_distance,
        .symmetric => .con_symmetric,
        .normal => .con_tangent,
        .direction => .con_angle,
        .path_length => .con_distance,
        .joint_angle => |j| if (j.value == 0) .con_tangent else .con_angle,
        .member => |m| switch (m.rel) {
            .parallel => .con_parallel,
            .equal => .con_equal,
            .angle => .con_angle,
            .perpendicular => .con_perpendicular,
        },
    };
}

fn skRefIcon(s: *const skl.Sketch, r: skl.Ref) icons.GIcon {
    const g = switch (r) {
        .point => return .geo_point,
        .geom => |g| g,
    };
    if (g >= s.geometry.items.len) return .geo_point;
    return switch (s.geometry.items[g].kind) {
        .point, .affine => .geo_point,
        .polar_grid => .geo_circle,
        .tessellation => .geo_segment,
        .segment => .geo_segment,
        .circle => .geo_circle,
        .arc => .geo_arc,
        .ellipse => |e| if (e.ends != null) .geo_arc else .geo_circle,
        .bezier => .geo_bezier,
        .line => .geo_line,
        .ray => .geo_ray,
    };
}

/// "Segment 4", "End of segment 4", "Centre of circle 2": a primitive as
/// its button's tooltip names it (numbered from 1, as drawn).
fn skRefName(buf: []u8, s: *const skl.Sketch, r: skl.Ref) []const u8 {
    const g: skl.GeomId = switch (r) {
        .point => |p| p.geom,
        .geom => |g| g,
    };
    if (g >= s.geometry.items.len) return "(removed)";
    const geo = s.geometry.items[g];
    const kind: []const u8 = if (geo.reference) (if (g == 0) "origin" else if (g == 1) "horizontal axis" else "vertical axis") else switch (geo.kind) {
        .point, .affine => "point",
        .segment => if (geo.construction) "construction segment" else "segment",
        .circle => if (geo.construction) "construction circle" else "circle",
        .arc => if (geo.construction) "construction arc" else "arc",
        .ellipse => |e| if (e.ends != null) (if (geo.construction) "construction elliptical arc" else "elliptical arc") else if (geo.construction) "construction ellipse" else "ellipse",
        .bezier => if (geo.construction) "construction Bézier curve" else "Bézier curve",
        .line => "construction line",
        .ray => "ray",
        .polar_grid => "polar grid",
        .tessellation => "tessellation",
    };
    var nb: [48]u8 = undefined;
    const role: []const u8 = switch (r) {
        .geom => "",
        .point => |p| switch (p.role) {
            .point => "",
            .start => "start of ",
            .end => "end of ",
            .centre => i18n.text("center of "),
            .origin => "origin of ",
            .node => skNodeName(&nb, p),
            .major => "first axis end of ",
            .minor => "second axis end of ",
            .control1 => "start's handle of ",
            .control2 => "end's handle of ",
            .through => "third point of ",
        },
    };
    const text = if (geo.reference) std.fmt.bufPrint(buf, "{s}{s}", .{ role, kind }) catch kind else std.fmt.bufPrint(buf, "{s}{s} {d}", .{ role, kind, g }) catch kind;
    if (text.len > 0) buf[0] = std.ascii.toUpper(buf[0]);
    return text;
}

/// A bind point named by where it is: "side 1, ring 2 of ", "last side,
/// last ring of ".
fn skNodeName(buf: []u8, p: skl.PointRef) []const u8 {
    var ib: [16]u8 = undefined;
    var jb: [16]u8 = undefined;
    const i = if (p.i == skl.geometry.last) "last side" else std.fmt.bufPrint(&ib, "side {d}", .{p.i + 1}) catch "side";
    const j = if (p.j == skl.geometry.last) "last ring" else std.fmt.bufPrint(&jb, "ring {d}", .{p.j + 1}) catch "ring";
    return std.fmt.bufPrint(buf, "{s}, {s} of ", .{ i, j }) catch "bind point of ";
}

/// For one selected construction geometry: the parameter that makes it
/// output while not 0 (a tile switches it on).
fn sketchPhysicalWhen(it: sketch_session.SkPlace) void {
    const saved_group = app.pushGroup("sketch.physical");
    defer app.popGroup(saved_group);
    if (doc.sk_sel.items.len != 1) return;
    const g: skl.GeomId = switch (doc.sk_sel.items[0]) {
        .curve => |c| c,
        .point => |r| if (r.role == .point) r.geom else return,
        .constraint => return,
        .piece => return,
        .crossing, .wire => return,
    };
    const geo = it.sketch.geometry.items[g];
    if (!geo.guides() or geo.kind == .line or geo.kind == .ray) return;
    app.heading("{s}", .{"Output while a parameter is on"}, 8250);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8251 });
    defer row.deinit();
    if (accepted.textField(@src(), geo.physical_when, .{ .expand = .horizontal, .font = .theme(.mono), .id_extra = g }, .{ .placeholder = "parameter (empty: never)" }, struct {
        fn no(t: []const u8) ?[]const u8 {
            return if (t.len > 0 and !skl.expr.validName(t)) "Not a parameter name. " else null;
        }
    }.no)) |name| _ = sketch_session.skEdit(.{ .physical_when = .{ .g = g, .param = name } });
    app.keyButton(@src(), "set", 0, .{ .gravity_y = 0.5 });
}

/// The parameter chosen to be changed, as its line has it: "name =
/// expression"; empty for a new one.
var sk_param_line: [128]u8 = undefined;
var sk_param_len: usize = 0;

/// The sketch's parameters: each with its expression and value; a line to
/// add or change one ("name = expression"), Enter or Set to apply.
fn sketchParameters(it: sketch_session.SkPlace) void {
    const saved_group = app.pushGroup("sketch.parameters");
    defer app.popGroup(saved_group);
    app.heading("{s}", .{"Parameters"}, 8300);
    for (it.sketch.params.items, 0..) |p, pi| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = pi });
        defer row.deinit();
        var tb: [160]u8 = undefined;
        const text = if (it.sketch.paramValue(p.name)) |v|
            (std.fmt.bufPrint(&tb, "{s} = {s}  ({d:.3})", .{ p.name, p.expr, v }) catch p.name)
        else |_|
            (std.fmt.bufPrint(&tb, "{s} = {s} (no value)", .{ p.name, p.expr }) catch p.name);
        // A click puts it in the entry, to change.
        if (dvui.labelClick(@src(), "{s}", .{text}, .{}, .{ .expand = .horizontal })) {
            sk_param_len = if (std.fmt.bufPrint(&sk_param_line, "{s} = {s}", .{ p.name, p.expr })) |l| l.len else |_| 0;
            sk_param_reset = true;
        }
        app.keyIcon(@src(), "remove-parameter", dvui.entypo.cross, @intCast(pi), .{ .gravity_y = 0.5 });
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9999 });
    defer row.deinit();
    {
        var te = dvui.textEntry(@src(), .{ .placeholder = "name = expression" }, .{ .expand = .horizontal, .font = .theme(.mono), .tag = "sketch.parameters.line" });
        defer te.deinit();
        const line = sk_param_line[0..sk_param_len];
        if (sk_param_reset) {
            sk_param_reset = false;
            te.textSet(line, false);
            te.textLayout.selection.moveCursor(line.len, false);
            dvui.focusWidget(te.data().id, null, null);
        }
        if (accepted.take(Param, te, line, {}, Param.read)) |p| {
            sk_param_len = 0;
            te.textSet("", false);
            _ = sketch_session.skEdit(.{ .param = .{ .name = p.name, .expr = p.expr } });
        } else if (dvui.focusedWidgetId() != te.data().id) sk_param_len = 0;
    }
    app.keyButton(@src(), "set", 0, .{ .gravity_y = 0.5 });
}

/// A parameter as its line gives it: "name = expression".
const Param = struct {
    name: []const u8,
    expr: []const u8,

    fn read(_: void, line: []const u8) accepted.Reading(Param) {
        if (std.mem.trim(u8, line, " ").len == 0) return .same;
        const eq = std.mem.indexOfScalar(u8, line, '=') orelse return .{ .no = "Write a parameter as name = expression. " };
        const name = std.mem.trim(u8, line[0..eq], " ");
        if (!skl.expr.validName(name)) return .{ .no = "A parameter's name is a letter or _, then letters, digits or _ (not a function's name). " };
        return .{ .value = .{ .name = name, .expr = std.mem.trim(u8, line[eq + 1 ..], " ") } };
    }
};

var sk_param_reset = false;

/// A sketch's properties, outside sketch mode.
pub fn sketchProperties(space: usize, index: usize) void {
    const saved_group = app.pushGroup("sketch-inset");
    defer app.popGroup(saved_group);
    const it = sketch_session.viewPlace(space, index) orelse return;
    app.propText("Sketch", "{s}", .{it.name}, 1);
    app.propText("Origin", "({d:.2}, {d:.2}) {s}", .{ it.at.x * app.lenPerMm(), it.at.y * app.lenPerMm(), app.lenSymbol() }, 2);
    if (sketch_on_canvas.sketchExtent(it)) |b| app.propText("Extent", "{d:.2} × {d:.2} {s}", .{ b.width() * app.lenPerMm(), b.height() * app.lenPerMm(), app.lenSymbol() }, 3);
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    if (it.sketch.analyse(doc.state.gpa, arena.allocator())) |x| {
        app.propText("Constrained", "{s}", .{if (x.fully_constrained) "fully" else "not fully"}, 4);
    } else |_| {}
    canvas_transform.objectProps(it.view, 9800);
    app.keyButton(@src(), "edit-sketch", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    // An enclosed sketch may be made a panel (or part) here.
    app.keyButton(@src(), "make-panel", 0, .{ .expand = .horizontal });
}

/// A sketch of the document (from the tree): its views, and where to place
/// one.
/// The document's sketches: how many, and New sketch (in its own space).
pub fn sketchesProperties() void {
    const saved_group = app.pushGroup("sketches");
    defer app.popGroup(saved_group);
    app.propText("Sketches", "{d}", .{doc.state.model.sketches.items.len}, 1);
    app.keyButton(@src(), "new-sketch", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    // Their captions' texts as a sheet: a row a caption, by name; the
    // default text, then a column a language.
    var captions: usize = 0;
    for (doc.state.model.sketches.items) |it| captions += it.captions.items.len;
    if (captions > 0) app.keyButton(@src(), "make-a-text-sheet", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

pub fn sketchDefProperties(index: usize) void {
    const saved_group = app.pushGroup("sketch");
    defer app.popGroup(saved_group);
    const sk = doc.state.model.sketchAt(index) catch return;
    app.propText("Name", "{s}", .{doc.state.model.nameOf(sk)}, 1);
    var views: usize = 0;
    for (doc.state.model.spaces.items) |sp| for (sp.sketch_views.items) |v| {
        if (refId(v.sketch) == sk.id) views += 1;
    };
    var panels: usize = 0;
    for (doc.state.model.panels.items) |pn| {
        if (refId(pn.sketch) == sk.id) panels += 1;
    }
    app.propText("Insets", "{d}", .{views}, 2);
    app.propText("Panels", "{d}", .{panels}, 3);
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    if (sk.sketch.analyse(doc.state.gpa, arena.allocator())) |x| {
        app.propText("Constrained", "{s}", .{if (x.fully_constrained) "fully" else "not fully"}, 4);
    } else |_| {}
    // Shown in a canvas or a frame: a view of it at the middle of what is
    // shown, or (enclosed) a panel there, its edge the sketch's outline.
    if (!doc.state.model.isHome(doc.shown_space)) {
        app.keyButton(@src(), "place-an-inset-here", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        app.keyButton(@src(), "insert-as-a-panel-here", 0, .{ .expand = .horizontal, .margin = .{ .y = 2 } });
        app.keyButton(@src(), "edit-in-its-own-space", 0, .{ .expand = .horizontal, .margin = .{ .y = 2, .h = 8 } });
    } else if (doc.sketch_edit != null) app.keyButton(@src(), "make-a-panel", 0, .{ .expand = .horizontal, .margin = .{ .y = 8, .h = 8 } });
    app.keyButton(@src(), "delete-sketch", 0, .{ .expand = .horizontal });
}

/// A sketch panel's own properties: its sketch, and how it cuts.
pub fn sketchPanelProperties(pi: usize) void {
    const saved_group = app.pushGroup("sketch-panel");
    defer app.popGroup(saved_group);
    const pn = doc.state.model.panels.items[pi].*;
    const si = doc.state.model.sketchIndex(refId(pn.sketch)) orelse return;
    app.propText("Outline from", "{s}", .{doc.state.model.nameOf(doc.state.model.sketches.items[si])}, 70);
    // Which of the sketch's drawings it carries.
    if (sketch_ribbon.several_drawings_ui) {
        const ar = dvui.currentWindow().arena();
        var names: std.ArrayList([]const u8) = .empty;
        var ids: std.ArrayList(layout.model.ObjectId) = .empty;
        for (doc.state.model.figures.items) |f| if (f.sketch == pn.sketch) {
            names.append(ar, f.name) catch return;
            ids.append(ar, f.id) catch return;
        };
        if (names.items.len > 0) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 73 });
            defer row.deinit();
            app.propName("Drawing");
            var choice: usize = 0;
            if (doc.state.model.panelDrawing(pi)) |fi| for (ids.items, 0..) |id, k| {
                if (id == doc.state.model.figures.items[fi].id) choice = k;
            };
            if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 73 })) app.actV(.setPanelDrawing, .{ pi, ids.items[choice] });
        }
    }
    var islands = pn.islands;
    if (app.tcheckbox(@src(), &islands, "Islands: a hole's holes stay solid", .{ .id_extra = 71 })) app.actV(.setPanelIslands, .{ pi, islands });
    app.keyButton(@src(), "edit-its-sketch", 0, .{ .expand = .horizontal, .id_extra = 72 });
}

// Tiles from sketches -------------------------------------------------------------
//
// A tile prototype takes its own copy of a fully constrained sketch (Apply,
// from the prototype's properties): the sketch's parameters chosen for the
// tile's horizontal and vertical size are set to each tile's size (mm), and
// it is solved again for that size, its closed profiles drawn on the tile at
// the offset from the tile's origin. Later edits to the sketch reach the
// prototype only when it is applied again. Construction geometry a parameter
// switches on is switched per tile, in the tile's properties.

/// Says so when offset `o` has fewer parallels than the `wanted`: no more
/// fit.
pub fn skOffsetFell(s: *const skl.Sketch, o: skl.GroupId, wanted: u32) bool {
    const n = skl.offset.copiesOf(s, o);
    if (n >= wanted) return false;
    sketch_session.tellKept(tools.parallelsFell(dvui.currentWindow().arena(), n, wanted) catch "No more fit. ");
    return true;
}
