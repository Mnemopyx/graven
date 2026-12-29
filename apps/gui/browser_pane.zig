const std = @import("std");
const dvui = @import("dvui");
const redraw = @import("redraw.zig");
const layout = @import("graven_layout");
const inspector = @import("inspector.zig");
const treerow = @import("treerow.zig");
const icons = @import("icons.zig");
const maturity = @import("maturity.zig");
const wasm_widgets = @import("wasm_widgets.zig");
const keymap = @import("keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const ui_labels = @import("labels.zig");
const canvas_insets = @import("canvas/insets.zig");
const sheet_view = @import("sheet/root.zig");
const Parent = layout.model.Parent;
const constrain = layout.constrain;
const app = @import("main.zig");
const doc = @import("doc.zig");
const canvas_select = @import("canvas/select.zig");
const canvas_grids = @import("canvas/grids.zig");
const canvas_dims = @import("canvas/dims.zig");
const flow_view = @import("flow/root.zig");
const menus = @import("menus.zig");
const sketch_session = @import("sketch/session.zig");
const canvas_panels = @import("canvas/panels.zig");
const canvas_arrays = @import("canvas/arrays.zig");

/// The Browser's modes, atop it in developer mode: the document's tree, or
/// the inspector (the owner, 2026-12-05: the inspector is the Browser's
/// developer mode). Outside developer mode, nothing: the tree alone.
pub fn browserModes() void {
    if (maturity.hidden("tools.inspector") or app.canvas_prompt) return;
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .x = 4, .w = 4, .y = 4, .h = 2 } });
    defer row.deinit();
    const ink = dvui.themeGet().color(.window, .text);
    inline for (.{ false, true }, 0..) |insp, i| {
        const on = inspector.open == insp;
        const label = if (insp) ui_labels.get("tree.mode-inspector") else ui_labels.get("tree.mode-document");
        if (dvui.labelClick(@src(), "{s}", .{label}, .{}, .{
            .id_extra = i,
            .tag = if (insp) "tree.mode-inspector" else "tree.mode-document",
            .padding = .{ .x = 8, .w = 8, .y = 2, .h = 3 },
            .color_text = .{ .color = if (on) ink else ink.opacity(0.55) },
            .font = if (on) dvui.Font.theme(.heading) else dvui.Font.theme(.body),
        })) inspector.open = insp;
    }
}

/// The editor's context as a path in the model, for the inspector: the
/// object it is, when it is one.
pub fn contextPath(c: app.Context) ?[]const u8 {
    const a = dvui.currentWindow().arena();
    const P = struct {
        fn parent(al: std.mem.Allocator, p: Parent) []const u8 {
            return switch (p) {
                .space => |i| std.fmt.allocPrint(al, "spaces[{d}]", .{i}) catch "",
                .panel => |i| std.fmt.allocPrint(al, "panels[{d}]", .{i}) catch "",
            };
        }
    };
    return switch (c) {
        .file => "",
        .space => |i| std.fmt.allocPrint(a, "spaces[{d}]", .{i}) catch null,
        .panel => |i| std.fmt.allocPrint(a, "panels[{d}]", .{i}) catch null,
        .region => |r| std.fmt.allocPrint(a, "{s}.regions[{d}]", .{ P.parent(a, r.parent), r.region }) catch null,
        .row => |r| std.fmt.allocPrint(a, "{s}.regions[{d}]", .{ P.parent(a, r.parent), r.region }) catch null,
        .grid => |g| std.fmt.allocPrint(a, "{s}.grids[{d}]", .{ P.parent(a, g.parent), g.index }) catch null,
        .art => |x| std.fmt.allocPrint(a, "panels[{d}].art[{d}]", .{ x.panel, x.index }) catch null,
        .view => |x| std.fmt.allocPrint(a, "spaces[{d}].views[{d}]", .{ x.space, x.index }) catch null,
        .layer => |x| std.fmt.allocPrint(a, "spaces[{d}].layers[{d}]", .{ x.space, x.index }) catch null,
        .image => |x| std.fmt.allocPrint(a, "spaces[{d}].images[{d}]", .{ x.space, x.index }) catch null,
        .figure_place => |x| std.fmt.allocPrint(a, "spaces[{d}].figure_places[{d}]", .{ x.space, x.index }) catch null,
        .guide => |x| std.fmt.allocPrint(a, "spaces[{d}].guides[{d}]", .{ x.space, x.index }) catch null,
        .sketch => |x| std.fmt.allocPrint(a, "spaces[{d}].sketch_views[{d}]", .{ x.space, x.index }) catch null,
        .sketch_def => |i| std.fmt.allocPrint(a, "sketches[{d}]", .{i}) catch null,
        .figure_def => |i| std.fmt.allocPrint(a, "figures[{d}]", .{i}) catch null,
        .image_file => |i| std.fmt.allocPrint(a, "image_files[{d}]", .{i}) catch null,
        .sketches => "sketches",
        .figures => "figures",
        .image_files => "image_files",
        .prototypes => "prototypes",
        .flows => "flows",
        .sheets => "sheets",
        .styles => "styles",
        .templates => "templates",
        .processes => "processes",
        .plans => "plans",
        .materials => "materials",
        .constraints => "constraints",
        .tile => |id| inspector.pathOfId(id),
        .group => |id| inspector.pathOfId(id),
        .prototype => |id| inspector.pathOfId(id),
        .flow => |id| inspector.pathOfId(id),
        .sheet => |id| inspector.pathOfId(id),
        .style => |id| inspector.pathOfId(id),
        .template => |id| inspector.pathOfId(id),
        .process => |id| inspector.pathOfId(id),
        .plan => |id| inspector.pathOfId(id),
        .material => |id| inspector.pathOfId(id),
        .constraint => |id| inspector.pathOfId(id),
        else => null,
    };
}

/// Developer mode on or off (maturity.zig): what is unfinished shown or
/// hidden; saved as a preference unless the run forced it.
pub fn setDeveloperMode(on: bool) void {
    maturity.on = on;
    maturity.forced = false;
    app.tell(if (on) "Developer mode on: unfinished features are shown. " else "Developer mode off: unfinished features are hidden. ");
}

/// The tree itself, in whatever holds it; scrolls by wheel, with no bars.
/// A filter above it.
pub fn treeContent() void {
    // Nothing to show until a part is made.
    if (app.canvas_prompt) return;
    treeFilterEntry();
    var scroll = dvui.scrollArea(@src(), .{ .vertical_bar = .hide, .horizontal_bar = .hide }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    // The body takes the keyboard after a choice in it (its keys: arrows,
    // Home, End, Enter, minus).
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
    defer body.deinit();
    tree_box_id = body.data().id;
    if (tree_seen == null or !tree_seen.?.eql(doc.state.context)) {
        tree_seen = doc.state.context;
        tree_scroll_due = true;
    }
    tree_rows.clearRetainingCapacity();
    tree_filter_next.clearRetainingCapacity();
    // The open file, at the top (the owner, 2026-12-15): its own tree.
    if (doc.part_open) {
        tree_part_current = true;
        tree_sel_len = selPath(&tree_sel_path).len;
        @memset(&tree_chain, 0);
        @memset(&tree_vis_chain, 0);
        var pb = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        defer pb.deinit();
        partTree();
    }
    // Graven's own, not the document's: after it, at the top level.
    tree_part_current = true;
    @memset(&tree_chain, 0);
    @memset(&tree_vis_chain, 0);
    extensionsTree();
    rowMenu();
    // What holds a match, for the next frame; drawn again when it differs.
    if (tree_filter_len > 0 and !sameKeys(&tree_filter_seen, &tree_filter_next)) redraw.ask();
    std.mem.swap(std.AutoHashMapUnmanaged(u64, void), &tree_filter_seen, &tree_filter_next);
    // Nothing to scroll to (the row is not drawn): nothing owed.
    tree_scroll_due = false;
    for (dvui.events()) |*e| {
        if (browserKey(e)) e.handle(@src(), body.data());
    }
}

fn sameKeys(a: *const std.AutoHashMapUnmanaged(u64, void), b: *const std.AutoHashMapUnmanaged(u64, void)) bool {
    if (a.count() != b.count()) return false;
    var it = a.keyIterator();
    while (it.next()) |k| if (!b.contains(k.*)) return false;
    return true;
}

/// Beside the filter: the project's spaces in one list, or grouped by type
/// (dim when off, as the Browser's modes are).
fn groupToggle() void {
    const ink = dvui.themeGet().color(.window, .text);
    if (dvui.labelClick(@src(), "{s}", .{ui_labels.get("tree.group-by-type")}, .{}, .{
        .tag = "tree.group-by-type",
        .gravity_y = 0.5,
        .padding = .{ .x = 8, .w = 4, .y = 2, .h = 3 },
        .color_text = .{ .color = if (group_by_type) ink else ink.opacity(0.55) },
        .font = if (group_by_type) dvui.Font.theme(.heading) else dvui.Font.theme(.body),
    }) or app.pressedByScript("tree.group-by-type")) group_by_type = !group_by_type;
}

/// The Browser's filter field: typing shows the rows whose names hold the
/// words, with what they lie in; Escape (or emptying it) gives the tree
/// back as it was left.
fn treeFilterEntry() void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer row.deinit();
    groupToggle();
    var te = dvui.textEntry(@src(), .{ .text_initial = treeFilter(), .placeholder = ui_labels.get("tree.filter") }, .{ .expand = .horizontal, .tag = "tree.filter", .margin = .{ .x = 4, .w = 4, .y = 2, .h = 4 } });
    defer te.deinit();
    const focused = dvui.focusedWidgetId() == te.data().id;
    if (focused) for (dvui.events()) |*e| {
        if (e.handled or e.evt != .key) continue;
        const k = e.evt.key;
        if (k.action != .down) continue;
        if (k.code == .escape) {
            e.handle(@src(), te.data());
            te.textSet("", false);
        } else if (k.code == .down or k.code == .enter) {
            // Into the rows: the first match chosen.
            e.handle(@src(), te.data());
            const first = for (tree_rows.items) |r| {
                if (r.match) break r;
            } else null;
            if (first) |r| chooseInBrowser(r.ctx) else focusBrowser();
        }
    };
    const t = te.textGet();
    const n = @min(t.len, tree_filter_buf.len);
    if (n != tree_filter_len or !std.mem.eql(u8, t[0..n], treeFilter())) {
        @memcpy(tree_filter_buf[0..n], t[0..n]);
        tree_filter_len = n;
        tree_filter_seen.clearRetainingCapacity();
        redraw.ask();
    }
}

/// The loaded extensions, each with its version.
fn extensionsTree() void {
    // Only the active (loaded) ones, in load order (the owner,
    // 2026-12-07): those not loaded are the extension manager's.
    const loaded = wasm_widgets.loaded();
    if (!treeNode(.extensions, "Extensions", 0, loaded.len > 0, false)) return;
    for (loaded) |li| {
        const i: usize = li;
        _ = treeNode(.{ .extension = i }, wasm_widgets.exts[i].name, 1, false, false);
    }
}

/// Whether the part the Browser lists now is the current one (its tree
/// starts open; another's closed).
var tree_part_current = true;

/// Whether the Browser groups the project's spaces under a heading per
/// type (Mnemopyx, 2026-12-19: one list in the project's order; grouping
/// by type allowed, not required). Saved as a preference.
pub var group_by_type = false;

/// A part's tree: the file (its name, or Untitled) at the top; under it
/// its spaces in the project's order, one list (the Graven Object Model's
/// first use, `layout.space_list`), or grouped under their types; then what
/// those spaces share and are made from, under Definitions.
fn partTree() void {
    const name = if (doc.state.file_name_set) doc.state.file_name else "Untitled";
    if (!treeNode(.file, name, 0, true, !doc.state.file_name_set)) return;
    const m = &doc.state.model;
    if (group_by_type) groupedSpaces() else {
        // An old part's worksheet: no spaces, its panels on the sheet.
        if (m.spaces.items.len == 0 and m.panels.items.len > 0) worksheetTree(1);
        for (m.space_list.items.items) |h| spaceRow(h, 1);
    }
    definitionsTree();
}

/// The spaces under a heading per type, each type's in the project's order.
fn groupedSpaces() void {
    const m = &doc.state.model;
    const sl = &m.space_list;
    // Canvases: the canvas and its frames (or an old part's worksheet).
    const canvases = m.panels.items.len > 0 or count(.canvas) > 0;
    if (treeNode(.canvases, "Canvases", 1, canvases, false) and canvases) {
        if (m.spaces.items.len == 0) worksheetTree(2) else for (sl.items.items) |h| if (sl.kindOf(h) == .canvas) spaceRow(h, 2);
    }
    if (treeNode(.sketches, "Sketches", 1, count(.sketch) > 0, false)) kindRows(.sketch);
    if (treeNode(.sheets, "Sheets", 1, count(.sheet) > 0, false)) kindRows(.sheet);
    // Always listed: where new flows are made.
    if (treeNode(.flows, "Flows", 1, count(.flow) > 0, false)) kindRows(.flow);
    // Manufacturing views: each plan opens in one.
    if (treeNode(.plans, "Manufacturing plans", 1, count(.plan) > 0, false)) kindRows(.plan);
}

fn count(k: layout.space_list.Kind) usize {
    const sl = &doc.state.model.space_list;
    var n: usize = 0;
    for (sl.items.items) |h| {
        if (sl.kindOf(h) == k) n += 1;
    }
    return n;
}

fn kindRows(k: layout.space_list.Kind) void {
    const sl = &doc.state.model.space_list;
    for (sl.items.items) |h| if (sl.kindOf(h) == k) spaceRow(h, 2);
}

/// One space's row, by its class, at `depth`, with what it holds below.
fn spaceRow(h: layout.space_list.Obj, depth: usize) void {
    const m = &doc.state.model;
    const sl = &m.space_list;
    const id = sl.idOf(h);
    switch (sl.kindOf(h)) {
        .canvas => if (m.spaceIndex(id)) |si| canvasRow(si, depth),
        .sketch => if (m.sketchIndex(id)) |i| sketchRow(i, depth),
        .sheet => if (m.sheetIndex(id)) |i| {
            _ = treeNode(.{ .sheet = id }, m.sheets.items[i].name, depth, false, false);
        },
        .flow => if (m.flowIndex(id)) |i| flowRow(m.flows.items[i], depth),
        .plan => if (m.planIndex(id)) |i| {
            // Its machine programs (G-code) under it.
            var n: usize = 0;
            for (m.machine_programs.items) |mp| {
                if (layout.model.refId(mp.plan) == id) n += 1;
            }
            if (treeNode(.{ .plan = id }, m.plans.items[i].name, depth, n > 0, false)) {
                for (m.machine_programs.items, 0..) |mp, k| if (layout.model.refId(mp.plan) == id) {
                    _ = treeNode(.{ .machine_program = k }, mp.name, depth + 1, false, false);
                };
            }
        },
    }
}

/// A sketch, with what its own space holds (a caption's track) and its
/// drawings (figures over it) below.
fn sketchRow(i: usize, depth: usize) void {
    const m = &doc.state.model;
    const sk = m.sketches.items[i].*;
    // What its own space holds is listed under it: whatever is made can
    // be chosen again.
    const home = m.homeOf(sk.id);
    const pi: Parent = .{ .space = home orelse 0 };
    const in_home = home != null and (m.regionsIn(pi).len > 0 or m.gridsIn(pi).len > 0);
    // Its drawings too: chosen here, they are what Insert figure places.
    // Also listed under Figures.
    var drawings: usize = 0;
    for (m.figures.items) |f| {
        if (layout.model.refId(f.sketch) == sk.id) drawings += 1;
    }
    const holds = in_home or drawings > 0;
    if (treeNode(.{ .sketch_def = i }, m.nameOf(sk), depth, holds, sk.default_name) and holds) {
        for (m.figures.items, 0..) |f, fi| {
            if (layout.model.refId(f.sketch) != sk.id) continue;
            // Salted: the same drawing also has a row under Figures.
            _ = treeNodeSalted(.{ .figure_def = fi }, m.nameOf(f), depth + 1, false, f.default_name, 0x5f20);
        }
        if (in_home) parentChildren(pi, depth + 1);
    }
}

/// A first-order flow (the owner, 2026-12-05), with its tracks in order;
/// one with none is unplaced. A track's own flow is its track's, not
/// listed (an unplaced one is: its track has gone).
fn flowRow(f: *const layout.model.Flow, depth: usize) void {
    const m = &doc.state.model;
    var lb: [96]u8 = undefined;
    const label = if (f.trackCount() == 0) std.fmt.bufPrint(&lb, "{s} · unplaced", .{f.name}) catch f.name else f.name;
    if (!treeNodeSalted(.{ .flow = f.id }, label, depth, f.trackCount() > 0, false, 0)) return;
    var track_it1 = f.trackIds();
    while (track_it1.next()) |tid| if (m.trackById(tid)) |t| {
        var tb: [160]u8 = undefined;
        const tname = trackPlaceLabel(&tb, t);
        // Salted: the same track also has a row on its panel.
        _ = treeNodeSalted(.{ .region = .{ .parent = t.parent, .region = t.region } }, tname, depth + 1, false, false, 0x5f10);
    };
}

/// What the file's spaces share and are made from: not spaces themselves,
/// listed together after the space types (anything made can be chosen
/// again).
fn definitionsTree() void {
    const m = &doc.state.model;
    if (!treeNode(.definitions, "Definitions", 1, true, false)) return;
    if (treeNode(.prototypes, "Tile prototypes", 2, m.prototypes.items.len > 0, false)) {
        for (m.prototypes.items) |p| _ = treeNode(.{ .prototype = p.id }, doc.state.model.nameOf(p), 3, false, false);
    }
    // Always listed: a document's styles are made here.
    if (treeNode(.styles, "Text styles", 2, m.styles.items.len > 0, false)) {
        for (m.styles.items) |st| _ = treeNode(.{ .style = st.id }, doc.state.model.nameOf(st), 3, false, false);
    }
    // What new flows' styles are copied from.
    if (m.templates.items.len > 0) if (treeNode(.templates, "Style templates", 2, true, false)) {
        for (m.templates.items) |t| _ = treeNode(.{ .template = t.id }, doc.state.model.nameOf(t), 3, false, false);
    };
    // Always listed: how panels are made is chosen here.
    if (treeNode(.processes, "Processes", 2, m.processes.items.len > 0, false)) {
        for (m.processes.items) |pr| _ = treeNode(.{ .process = pr.id }, pr.profile.name, 3, false, false);
    }
    if (treeNode(.materials, "Materials", 2, m.materials.items.len > 0, false)) {
        for (m.materials.items) |mt| _ = treeNode(.{ .material = mt.id }, mt.material.name, 3, false, false);
    }
    // Always listed: where figures are imported into.
    if (treeNode(.figures, "Figures", 2, m.figures.items.len > 0, false)) {
        for (m.figures.items, 0..) |f, i| _ = treeNode(.{ .figure_def = i }, doc.state.model.nameOf(f), 3, false, f.default_name);
    }
    if (m.image_files.items.len > 0) if (treeNode(.image_files, "Images", 2, true, false)) {
        for (m.image_files.items, 0..) |f, i| _ = treeNode(.{ .image_file = i }, f.name, 3, false, false);
    };
    // Always listed: where 3D models (STEP files) are imported.
    if (treeNode(.references3d, "3D models", 2, m.references3d.items.len > 0, false)) {
        for (m.references3d.items, 0..) |r, i| _ = treeNode(.{ .reference3d = i }, r.name, 3, false, false);
    }
    // Every constraint, wherever it is and whether what it names is still
    // there (the owner, 2026-11-24): one place to choose any of them.
    if (m.constraints.items.len > 0) if (treeNode(.constraints, "Constraints", 2, true, false)) {
        for (m.constraints.items) |c| {
            var b: [300]u8 = undefined;
            _ = treeNode(.{ .constraint = c.id }, canvas_dims.constraintText(&b, c.*), 3, false, false);
        }
    };
}

/// A table's columns as typed: "auto" (or empty, "*") shares what is
/// left, "2*" takes two shares, a number is a width in mm.
fn tableColumnsText(cols: []const layout.model.TableColumn) []const u8 {
    const ar = dvui.currentWindow().arena();
    var out: std.ArrayList(u8) = .empty;
    for (cols, 0..) |c, k| {
        if (k > 0) out.appendSlice(ar, ", ") catch {};
        if (c.width > 0) out.print(ar, "{d}", .{c.width}) catch {} else if (c.share != 1) out.print(ar, "{d}*", .{c.share}) catch {} else out.appendSlice(ar, "auto") catch {};
    }
    return out.items;
}

fn parseTableColumns(text: []const u8) ?[]const layout.model.TableColumn {
    const ar = dvui.currentWindow().arena();
    var out: std.ArrayList(layout.model.TableColumn) = .empty;
    var it = std.mem.splitScalar(u8, text, ',');
    while (it.next()) |raw| {
        const t = std.mem.trim(u8, raw, " ");
        if (t.len == 0 or std.mem.eql(u8, t, "auto") or std.mem.eql(u8, t, "*")) {
            out.append(ar, .{}) catch return null;
        } else if (t[t.len - 1] == '*') {
            const v = std.fmt.parseFloat(f64, std.mem.trim(u8, t[0 .. t.len - 1], " ")) catch return null;
            out.append(ar, .{ .share = v }) catch return null;
        } else {
            const v = std.fmt.parseFloat(f64, std.mem.trimEnd(u8, std.mem.trimEnd(u8, t, "m"), " ")) catch return null;
            if (!(v > 0)) return null;
            out.append(ar, .{ .width = v }) catch return null;
        }
    }
    return if (out.items.len > 0) out.items else null;
}

/// A table's layout properties (columns, padding, rules), from `n`; true
/// when `t` was changed.
pub fn tableLayoutProps(t: *layout.model.TileTable, n: usize) bool {
    var changed = false;
    if (app.textProp("Columns", tableColumnsText(t.columns), n)) |typed| {
        if (parseTableColumns(typed)) |cols| {
            t.columns = cols;
            changed = true;
        } else app.tell("Columns: widths in mm, or auto (or 2* for two shares of what is left), separated by commas. ");
    }
    if (canvas_grids.measureProp("Padding, mm", t.padding, 0, 100, n + 1)) |v| {
        t.padding = v;
        changed = true;
    }
    inline for (.{ .{ "Rule under the header", "header" }, .{ "Rules between rows", "rows" }, .{ "Rules between columns", "columns" }, .{ "Frame", "frame" } }, 0..) |r, i| {
        var on = @field(t.rules, r[1]);
        if (app.tcheckbox(@src(), &on, r[0], .{ .id_extra = n + 2 + i })) {
            @field(t.rules, r[1]) = on;
            changed = true;
        }
    }
    if (changed and t.pen.obj() == null) t.pen = doc.state.model.refFor(layout.model.StrokeStyle, tablePen());
    return changed;
}

/// The pen tables' rules are drawn in: the document's first stroke style,
/// else a new hairline one.
pub fn tablePen() layout.model.ObjectId {
    if (doc.state.model.stroke_styles.items.len > 0) return doc.state.model.stroke_styles.items[0].id;
    return app.act(.addStrokeStyle, .{ "Table rule", layout.figure.Stroke{ .color = .{ .r = 0x1d, .g = 0x1d, .b = 0x1b }, .width = layout.model.measure.mm(0.25) } }) catch .none;
}

/// A table on a workspace or panel (plan 4): where it sits, its sheet
/// range and its layout.
pub fn canvasTableProperties(parent: Parent, id: layout.model.ObjectId) void {
    const saved_group = app.pushGroup("table");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const t = for (m.tablesIn(parent)) |ct| {
        if (ct.id == id) break ct;
    } else return;
    var next = t.*;
    var origin = doc.state.model.posOf(t);
    var changed = false;
    var new_name = doc.state.model.nameOf(t);
    if (app.textProp("Name", doc.state.model.nameOf(t), 1)) |name| {
        new_name = name;
        changed = true;
    }
    if (canvas_grids.numberProp("Left, mm", doc.state.model.posOf(t).x, -100000, 100000, 2)) |v| {
        origin.x = v;
        changed = true;
    }
    if (canvas_grids.numberProp("Top, mm", origin.y, -100000, 100000, 3)) |v| {
        origin.y = v;
        changed = true;
    }
    if (canvas_grids.measureProp("Width, mm", t.width, 1, 100000, 4)) |v| {
        next.width = v;
        changed = true;
    }
    if (m.sheetIndex(layout.model.refId(t.source.sheet))) |si| app.propText("Sheet", "{s}", .{m.sheets.items[si].name}, 5) else app.propText("Sheet", "none (removed)", .{}, 5);
    inline for (.{ .{ "First row", "first_row" }, .{ "First column", "first_col" }, .{ "Rows shown", "rows" }, .{ "Columns shown", "cols" } }, 0..) |f, i| {
        const shown: f64 = @floatFromInt(@field(t.source, f[1]) + @as(u32, if (i < 2) 1 else 0));
        if (canvas_grids.numberProp(f[0], shown, if (i < 2) 1 else 0, 100000, 6 + i)) |v| {
            const k: u32 = @intFromFloat(@max(0, @round(v)));
            @field(next.source, f[1]) = if (i < 2) k -| 1 else k;
            changed = true;
        }
    }
    var header = t.source.header;
    if (app.tcheckbox(@src(), &header, "Header of column names", .{ .id_extra = 10 })) {
        next.source.header = header;
        changed = true;
    }
    if (header) if (canvas_grids.numberProp("Names from row", @floatFromInt(t.source.header_row + 1), 1, 100000, 31)) |v| {
        next.source.header_row = @as(u32, @intFromFloat(@max(1, @round(v)))) - 1;
        changed = true;
    };
    if (tableLayoutProps(&next.table, 11)) changed = true;
    if (changed) app.actM(app.mergeKey(.{ "canvas table", id }), .setCanvasTable, .{ parent, id, next, origin, new_name }) catch app.tell("That table cannot be set so. ");
    app.keyButton(@src(), "remove-table", 0, .{ .id_extra = 30, .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A track's name with where it is: its panel's name, unless it lies on
/// the canvas or a frame itself.
pub fn trackPlaceLabel(buf: []u8, t: layout.model.TrackRef) []const u8 {
    const name = doc.state.model.nameOf(doc.state.model.regionsIn(t.parent)[t.region]);
    const pi = t.parent.panelIndex() orelse return name;
    return std.fmt.bufPrint(buf, "{s} (on {s})", .{ name, doc.state.model.nameOf(doc.state.model.panels.items[pi]) }) catch name;
}

/// The worksheet's branch: its panels, their labels, regions, rows and
/// tiles.
/// A canvas or frame, with its groups, insets, images, figures, loose
/// objects and panels.
fn canvasRow(si: usize, depth: usize) void {
    const m = &doc.state.model;
    const sp = m.spaces.items[si];
    var tb: [64]u8 = undefined;
    const title = if (m.isCanvas(si)) std.fmt.bufPrint(&tb, "Canvas, {s}", .{m.units.symbol()}) catch "Canvas" else m.nameOf(sp);
    if (!treeNode(.{ .space = si }, title, depth, true, sp.default_name)) return;
    const d = depth + 1;
    for (sp.groups.items) |g| {
        if (m.parentGroup(g.id) == null) groupTree(g.id, d);
    }
    for (sp.views.items, 0..) |sv, vi| _ = treeNode(.{ .view = .{ .space = si, .index = vi } }, m.nameOf(sv), d, false, false);
    for (sp.images.items, 0..) |im, ii| {
        var ib: [96]u8 = undefined;
        _ = treeNode(.{ .image = .{ .space = si, .index = ii } }, std.fmt.bufPrint(&ib, "Image {s}", .{m.nameOf(im)}) catch m.nameOf(im), d, false, false);
    }
    for (sp.figure_places.items, 0..) |fp, k| {
        var fb: [96]u8 = undefined;
        _ = treeNode(.{ .figure_place = .{ .space = si, .index = k } }, std.fmt.bufPrint(&fb, "Figure {s}", .{m.nameOf(fp)}) catch m.nameOf(fp), d, false, false);
    }
    parentChildren(.{ .space = si }, d);
    for (m.panels.items, 0..) |panel, pi| {
        if (layout.model.refId(panel.space) != sp.id) continue;
        if (!treeNode(.{ .panel = pi }, m.nameOf(panel), d, hasChildren(panel.*), panel.default_name)) continue;
        parentChildren(.{ .panel = pi }, d + 1);
    }
}

/// An old part's worksheet (no spaces): its panels.
fn worksheetTree(depth: usize) void {
    const sheet = doc.state.model.sheet;
    if (!treeNode(.worksheet, sheet.name, depth, doc.state.model.panels.items.len > 0, sheet.default_name)) return;
    for (doc.state.model.panels.items, 0..) |panel, pi| {
        if (!treeNode(.{ .panel = pi }, doc.state.model.nameOf(panel), depth + 1, hasChildren(panel.*), panel.default_name)) continue;
        parentChildren(.{ .panel = pi }, depth + 2);
    }
}

/// A group in the tree: its name and size, and the groups nested in it.
fn groupTree(id: layout.model.ObjectId, d: usize) void {
    const g = doc.state.model.group(id) orelse return;
    var tb: [96]u8 = undefined;
    var nested = false;
    for (g.members.items) |mb| {
        if (doc.state.model.group(mb.id()) != null) nested = true;
    }
    const text = std.fmt.bufPrint(&tb, "Group “{s}” ({d})", .{ doc.state.model.nameOf(g), g.members.items.len }) catch doc.state.model.nameOf(g);
    if (!treeNode(.{ .group = id }, text, d, nested, false)) return;
    for (g.members.items) |mb| {
        if (doc.state.model.group(mb.id()) != null) groupTree(mb.id(), d + 1);
    }
}

fn hasChildren(panel: layout.model.Face) bool {
    return panel.content.regions.items.len > 0 or panel.content.art.items.len > 0 or panel.content.grids.items.len > 0 or panel.content.tables.items.len > 0;
}

/// A panel's art, or a workspace's or a panel's grids and content layouts
/// (with their rows and tiles), in the tree, from depth `d`.
fn parentChildren(pi: Parent, d: usize) void {
    var name_buf: [64]u8 = undefined;
    {
        if (pi.panelIndex()) |pn| for (doc.state.model.panels.items[pn].content.art.items, 0..) |pa, ai| {
            if (!pa.isFill()) _ = treeNode(.{ .art = .{ .panel = pn, .index = ai } }, pa.name, d, false, false);
        };
        for (doc.state.model.gridsIn(pi), 0..) |g, gi| _ = treeNode(.{ .grid = .{ .parent = pi, .index = gi } }, doc.state.model.nameOf(g), d, false, g.default_name);
        for (doc.state.model.tablesIn(pi)) |t| _ = treeNode(.{ .table = .{ .parent = pi, .id = t.id } }, doc.state.model.nameOf(t), d, false, false);
        for (doc.state.model.regionsIn(pi), 0..) |region, ri| {
            // The rows lying in it; in a thread, numbered through the
            // thread's flow, and named by their place in this track.
            const here = flow_view.tracksIn(pi, ri);
            // A track is one line: its keys straight under it, no row.
            const one = region.kind == .track;
            const has = if (one) for (here) |pt| {
                if (segmentFilled(pi, pt)) break true;
            } else false else here.len > 0;
            if (!treeNode(.{ .region = .{ .parent = pi, .region = ri } }, doc.state.model.nameOf(region), d, has, false)) continue;
            for (here) |pt| {
                const rowi = pt.track;
                const flow_ri = pt.region;
                const title = std.fmt.bufPrint(&name_buf, "{s} {d}", .{ canvas_arrays.trackWord(region.major()), pt.local + 1 }) catch "Row";
                // What the flow put in this segment, from the last solve.
                const placed_items: []const layout.place.PlacedItem = if (app.placedOf(pi)) |pl| pl.items else &.{};
                const filled = segmentFilled(pi, pt);
                if (!one) if (!treeNode(.{ .row = .{ .parent = pt.flow_parent, .region = flow_ri, .row = rowi } }, title, d + 1, filled, false)) continue;
                for (placed_items) |it| {
                    if (!it.flow_parent.eql(pt.flow_parent) or it.region != flow_ri or it.segment != rowi) continue;
                    // Blanks, runs and breaks are not things to select here.
                    const id = (flow_view.modelItem(pi, it) orelse continue).tileOf() orelse continue;
                    if (doc.state.model.proto(doc.state.model.tileConst(id).protoId()).spacer) continue;
                    const t = doc.state.model.tileConst(id);
                    const tracks = doc.state.model.prototypeOf(id).tracks.items;
                    const empty: []u8 = &.{};
                    const legend: []u8 = if (tracks.len > 0) (doc.state.model.tileTrackText(dvui.currentWindow().arena(), id, tracks[0].id) catch empty) else empty;
                    // One line in the tree.
                    for (legend) |*ch| if (ch.* == '\n') {
                        ch.* = ' ';
                    };
                    const text = std.fmt.bufPrint(&name_buf, "{s}  {s}", .{ t.designator, legend }) catch t.designator;
                    _ = treeNode(.{ .tile = id }, text, if (one) d + 1 else d + 2, false, false);
                }
            }
        }
    }
}

/// Whether placed segment `pt` (on panel `pi`) holds anything but breaks,
/// from the last solve.
fn segmentFilled(pi: Parent, pt: layout.place.PlacedTrack) bool {
    const placed_items: []const layout.place.PlacedItem = if (app.placedOf(pi)) |pl_| pl_.items else &.{};
    for (placed_items) |it| {
        if (it.flow_parent.eql(pt.flow_parent) and it.region == pt.region and it.segment == pt.track and !flow_view.isBreak(pi, it)) return true;
    }
    return false;
}

/// One tree row: an open/close arrow when it has children, and its name,
/// highlighted when it is the context and in italic when the app chose it.
/// Returns whether it is open.
pub fn treeNode(ctx: app.Context, text: []const u8, depth: usize, has_children: bool, default: bool) bool {
    return treeNodeSalted(ctx, text, depth, has_children, default, 0);
}

/// A tree row; `salt` tells apart two rows for one context (a track under
/// its panel and under its flow).
/// The Browser's path to the node being drawn, by depth, for its tag.
var tree_path: [12][]const u8 = @splat("");

fn treePathTag(depth: usize, text: []const u8, suffix: []const u8) []const u8 {
    const d = @min(depth, tree_path.len - 1);
    tree_path[d] = text;
    var w: std.Io.Writer.Allocating = .init(dvui.currentWindow().arena());
    w.writer.writeAll("tree") catch {};
    for (tree_path[0 .. d + 1]) |part| w.writer.print("/{s}", .{part}) catch {};
    w.writer.writeAll(suffix) catch {};
    // Two rows of one name under one parent (a panel's cutouts, each
    // named by its fill style) numbered "#2", "#3", as other repeated tags.
    return app.uniqueTag(w.written());
}

fn treeNodeSalted(ctx: app.Context, text: []const u8, depth: usize, has_children: bool, default: bool, salt: u64) bool {
    const key = ctx.key();
    const fkey = foldKey(ctx);
    const d = @min(depth, tree_chain.len - 1);
    const node_tag = treePathTag(depth, text, "");
    const id: usize = @truncate(key ^ salt);
    const filtering = tree_filter_len > 0;
    // While filtering: a row shows when its name matches, or (as the last
    // frame found) something inside it does; every branch is walked.
    // (A row shown twice, a track under its panel and its flow, is told
    // apart by its salt.)
    const vkey = fkey ^ salt;
    const matches = filtering and std.ascii.findIgnoreCase(text, treeFilter()) != null;
    if (matches) for (tree_vis_chain[0..d]) |k| {
        if (k != 0) tree_filter_next.put(doc.state.gpa, k, {}) catch {};
    };
    tree_chain[d] = fkey;
    @memset(tree_chain[d + 1 ..], 0);
    tree_vis_chain[d] = vkey;
    @memset(tree_vis_chain[d + 1 ..], 0);
    if (filtering and !matches and !tree_filter_seen.contains(vkey)) return true;
    const open = if (filtering) true else foldOpen(fkey, d, foldDefault(ctx));
    // The row that holds the context, while it is closed: where the
    // context is, derived from it each frame.
    const holds = has_children and !open and tree_part_current and selPathHas(fkey);
    const selected = doc.state.context.eql(ctx);
    if (tree_part_current) tree_rows.append(doc.state.gpa, .{ .ctx = ctx, .fkey = fkey, .depth = depth, .has_children = has_children, .open = open, .match = matches }) catch {};
    var row = dvui.box(@src(), .{ .dir = .horizontal }, treerow.rowOptions(depth, id, if (selected) app.colors.accent_tint else if (holds) dvui.themeGet().focus.opacity(0.16) else null));
    defer row.deinit();
    if ((selected or holds) and tree_scroll_due) {
        tree_scroll_due = false;
        dvui.scrollTo(.{ .screen_rect = row.data().borderRectScale().r });
    }
    if (has_children) {
        var chev = treerow.chevron;
        chev.tag = std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}#open", .{node_tag}) catch null;
        if (app.tbuttonIcon(@src(), if (open) ui_labels.get("tree.close") else ui_labels.get("tree.open"), if (open) dvui.entypo.chevron_small_down else dvui.entypo.chevron_small_right, .{}, if (holds) .{ .fill_color = .{ .color = dvui.themeGet().focus } } else .{}, chev)) {
            // Alt+click: the whole branch, as in most design apps.
            setFold(fkey, !open, dvui.currentWindow().modifiers.alt());
            focusBrowser();
        }
    } else treerow.noChevron();
    const flagged = switch (ctx) {
        .panel => |pi| canvas_panels.panelIssue(pi) != null,
        .constraint => |cid| if (canvas_dims.constraintById(cid)) |c| constrain.abandoned(&doc.state.model, c) or canvas_select.constraintIssue(cid) != null else false,
        else => false,
    };
    var label_wd: dvui.WidgetData = undefined;
    defer if (selected) treerow.chosenBar(&label_wd, app.colors.accent);
    // The row's kind and what it holds, after its name (drawn when the
    // name is, below).
    defer {
        const k = rowKind(ctx);
        treerow.kind(if (std.mem.eql(u8, k, text)) "" else k);
        var cb: [24]u8 = undefined;
        treerow.figure(if (insideCount(ctx)) |n| (std.fmt.bufPrint(&cb, "{d}", .{n}) catch "") else "");
    }
    // A right click (or a touch held) on a row with a pop-up: the row
    // chosen and its verbs offered (Mnemopyx, 15 Dec: the object-oriented
    // way to act on the selection, never the only way).
    if (menuItems(ctx).len > 0 or hasHosts(ctx)) {
        const rr = row.data().borderRectScale().r;
        for (dvui.events()) |*e| {
            if (e.evt != .mouse or e.handled) continue;
            const me = e.evt.mouse;
            if (me.action != .press or me.button != .right or !rr.contains(me.p)) continue;
            e.handle(@src(), row.data());
            // The pop-up stays open while the pane it opens from has
            // the focus.
            dvui.focusSubwindow(dvui.subwindowCurrentId(), null);
            chooseInBrowser(ctx);
            menu_at = .{ .ctx = ctx, .p = me.p.toNatural() };
        }
    }
    if (dvui.labelClick(@src(), "{s}", .{text}, .{}, .{
        .data_out = &label_wd,
        .tag = node_tag,
        // While filtering, the rows shown only for what is inside them dimmed.
        .color_text = if (flagged) .{ .color = app.colors.overflow } else if (filtering and !matches) .{ .color = dvui.themeGet().color(.control, .text).opacity(0.55) } else null,
        .padding = treerow.name_padding,
        .gravity_y = 0.5,
        .font = app.styled(if (depth == 0) .theme(.heading) else .theme(.body), default),
    })) {
        // Twice on a canvas or a frame: its view fills the window (or the
        // splits come back). Twice on a sketch (or an inset of one): the
        // sketch editor, its own space in a tab of the active window.
        const now = std.Io.Clock.awake.now(dvui.io).toMilliseconds();
        if (tree_click.key == key and now - tree_click.ms < 400) {
            tree_click = .{};
            switch (ctx) {
                .space => |sp| app.showSpaceViewport(sp),
                .sheet => |sh| sheet_view.showSheetView(sh),
                .sketch_def => |si| {
                    app.open_sketch_pending = si;
                    redraw.ask();
                    return open;
                },
                .sketch => |v| {
                    sketch_session.editInOwnSpace(.{ .space = v.space, .index = v.index });
                    return open;
                },
                .flow => |fid| {
                    flow_view.view.open_flow_pending = fid;
                    redraw.ask();
                    return open;
                },
                else => {},
            }
        } else tree_click = .{ .key = key, .ms = now };
        chooseInBrowser(ctx);
    }
    return open;
}

/// The Browser's pop-up, open on a row's object at `p`.
/// It opens the frame after the press, past the press's own focus event
/// (which closes a pop-up it lands outside of).
var menu_at: ?struct { ctx: app.Context, p: dvui.Point.Natural, fresh: bool = true } = null;

/// `button`: the registry button it presses, where it is no action of a key.
const MenuItem = struct { id: []const u8, action: ?keymap.ActionId = null, button: []const u8 = "", sep: bool = false };

/// The pop-up's items for a row: each an action the ribbon (or a key)
/// reaches too.
fn menuItems(ctx: app.Context) []const MenuItem {
    return switch (ctx) {
        .flow => &flow_menu,
        .panel => &panel_menu,
        else => &.{},
    };
}

const panel_menu = [_]MenuItem{
    .{ .id = "browser.menu.add-closed-track", .button = "panel.add-closed-track" },
};

const flow_menu = [_]MenuItem{
    .{ .id = "browser.menu.open-flow-workspace", .action = kact("flow.open") },
    .{ .id = "browser.menu.export-as-rtf", .action = kact("flow.export-rtf") },
    .{ .id = "browser.menu.make-independent", .action = kact("flow.make-independent") },
    .{ .id = "browser.menu.remove-flow", .action = kact("flow.remove"), .sep = true },
};

/// Whether an inset of space `ctx` can stand somewhere.
fn hasHosts(ctx: app.Context) bool {
    const of = switch (ctx) {
        .space => |si| si,
        else => return false,
    };
    for (0..doc.state.model.spaces.items.len) |host| if (canvas_insets.canStandIn(of, host)) return true;
    return false;
}

/// A space's own items: an inset of it placed in each other that can hold it.
fn insetItems(space: usize, fm: anytype) void {
    for (0..doc.state.model.spaces.items.len) |host| {
        if (!canvas_insets.canStandIn(space, host)) continue;
        const tag = app.uniqueTag(if (host == 0) "inset.place-in.canvas" else "inset.place-in.frame");
        var mi = dvui.menuItem(@src(), .{}, .{ .expand = .horizontal, .id_extra = host, .tag = tag });
        defer mi.deinit();
        dvui.labelNoFmt(@src(), canvas_insets.placeInLabel(host), .{}, mi.style().strip().override(.{ .label = .{ .for_id = mi.data().id }, .expand = .horizontal }));
        if (mi.activeRect() == null and !app.pressedByScript(tag)) continue;
        doc.state.context = .{ .space = space };
        app.pushButtonEvent("inset.place-in.*", @intCast(host));
        fm.close();
    }
}

/// Whether item `it` applies to the row's object now (an item that
/// cannot is left out, as its ribbon tile is faint).
fn menuApplies(ctx: app.Context, it: MenuItem) bool {
    const m = &doc.state.model;
    return switch (ctx) {
        .flow => |id| blk: {
            const fi = m.flowIndex(id) orelse break :blk false;
            const f = m.flows.items[fi];
            if (it.action == kact("flow.export-rtf")) break :blk f.markup.isPlain();
            if (it.action == kact("flow.make-independent")) break :blk !f.first_order;
            break :blk true;
        },
        else => true,
    };
}

/// The pop-up, while open: each item runs its action on the row's
/// object, its key shown beside it.
fn rowMenu() void {
    const at = menu_at orelse return;
    if (at.fresh) {
        menu_at.?.fresh = false;
        redraw.ask();
        return;
    }
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = &menu_at, .close = struct {
        fn f(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
            menu_at = null;
        }
    }.f });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = .{ .x = at.p.x, .y = at.p.y, .w = 0, .h = 0 } }, .{});
    defer fm.deinit();
    const saved = app.pushGroup("browser.menu");
    defer app.popGroup(saved);
    const ink = dvui.themeGet().color(.window, .text);
    if (at.ctx == .space) insetItems(at.ctx.space, fm);
    for (menuItems(at.ctx), 0..) |it, i| {
        if (!menuApplies(at.ctx, it)) continue;
        if (it.sep and i > 0) _ = dvui.separator(@src(), .{ .expand = .horizontal, .id_extra = i });
        const tag = app.uniqueTag(it.id);
        var mi = dvui.menuItem(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag });
        defer mi.deinit();
        const chosen = mi.activeRect() != null or app.pressedByScript(tag);
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        const base = mi.style().strip().override(.{ .label = .{ .for_id = mi.data().id } });
        dvui.labelNoFmt(@src(), ui_labels.of(it.id) orelse it.id, .{}, base.override(.{ .expand = .horizontal }));
        var kb: [48]u8 = undefined;
        if (if (it.action) |a| keymap.shortcut(&kb, kmode("global"), a, 0) else null) |sc| {
            dvui.labelNoFmt(@src(), sc, .{}, mi.style().strip().override(.{ .padding = .{ .x = 28, .y = 0, .w = 0, .h = 0 }, .color_text = .{ .color = ink.opacity(0.55) } }));
        }
        if (chosen) {
            doc.state.context = at.ctx;
            if (it.action) |a| {
                _ = app.runButtonAction(.{ .action = a, .arg = 0 });
            } else app.pushButtonEvent(it.button, 0);
            fm.close();
        }
    }
}

/// What a Browser row is, for its kind column: an object's kind; nothing
/// for a list of them (its name says it).
fn rowKind(ctx: app.Context) []const u8 {
    return switch (ctx) {
        .sketches, .figures, .image_files, .references3d, .prototypes, .flows, .sheets, .styles, .templates, .processes, .plans, .materials, .constraints, .file, .extensions => "",
        // Its version, where the kind would go.
        .extension => |i| if (i < wasm_widgets.exts.len) wasm_widgets.exts[i].version else "",
        else => ctx.kindName(),
    };
}

/// How many objects a Browser row holds, where it is a list or a
/// container; null where that says nothing (a style, a tile).
fn insideCount(ctx: app.Context) ?usize {
    const m = &doc.state.model;
    return switch (ctx) {
        .sketches => m.sketches.items.len,
        .figures => m.figures.items.len,
        .image_files => m.image_files.items.len,
        .prototypes => m.prototypes.items.len,
        .flows => m.flows.items.len,
        .sheets => m.sheets.items.len,
        .styles => m.styles.items.len,
        .templates => m.templates.items.len,
        .processes => m.processes.items.len,
        .plans => m.plans.items.len,
        .materials => m.materials.items.len,
        .constraints => m.constraints.items.len,
        .extensions => wasm_widgets.loaded().len,
        .space => |si| blk: {
            if (si >= m.spaces.items.len) break :blk null;
            const sp = m.spaces.items[si];
            var n: usize = sp.regions.items.len + sp.grids.items.len + sp.images.items.len + sp.figure_places.items.len + sp.sketch_views.items.len + sp.views.items.len;
            for (m.panels.items) |p| {
                if (layout.model.refId(p.space) == sp.id) n += 1;
            }
            break :blk n;
        },
        .panel => |pi| if (pi < m.panels.items.len) m.panels.items[pi].content.regions.items.len + m.panels.items[pi].content.grids.items.len + m.panels.items[pi].content.art.items.len else null,
        .sketch_def => |i| blk: {
            if (i >= m.sketches.items.len) break :blk null;
            var n: usize = 0;
            for (m.figures.items) |f| {
                if (layout.model.refId(f.sketch) == m.sketches.items[i].id) n += 1;
            }
            break :blk if (n > 0) n else null;
        },
        else => null,
    };
}

/// When and which Browser row was last clicked, for double-clicks.
var tree_click: struct { key: u64 = 0, ms: i64 = 0 } = .{};

/// A context chosen in the Browser, by a click or its keys: shown where it
/// lies, the Browser keeping the keyboard (Enter hands it to the canvas;
/// keys it does not take, Delete among them, still reach the canvas).
fn chooseInBrowser(ctx: app.Context) void {
    doc.state.context = ctx;
    app.bringUpContext(ctx);
    focusBrowser();
}

// The Browser's folds --------------------------------------------------------
//
// A node opens or closes only when the user says: its chevron, Alt+click
// for its whole branch, Reveal in Browser, the Browser's keys. Nothing
// chosen on the canvas or made opens anything (the owner, 2026-12-02);
// instead the closed row that holds the context is tinted, its chevron in
// the accent colour, derived from the context each frame. Each word on a
// node is stamped with when it was said, so a branch closed later outranks
// a node inside it opened earlier, with nothing walked. They are kept in
// the file with its views.

/// What was said of a node (`foldKey`): itself, and its whole branch.
pub const Fold = struct {
    open: bool = false,
    at: u64 = 0,
    branch_open: bool = false,
    branch_at: u64 = 0,
};

/// The stamp of the last fold said.
pub var fold_clock: u64 = 0;

/// The fold keys of the rows drawn above the one being drawn, by depth;
/// and the same with each row's salt, for the filter.
var tree_chain: [16]u64 = @splat(0);

var tree_vis_chain: [16]u64 = @splat(0);

/// A node's own key for its fold: by the object's id where it has one, so a
/// fold stays with its object when others before it go.
pub fn foldKey(ctx: app.Context) u64 {
    const m = &doc.state.model;
    var h: std.hash.Wyhash = .init(0xf01d);
    switch (ctx) {
        .panel => |pi| if (pi < m.panels.items.len and m.panels.items[pi].id != .none) {
            std.hash.autoHash(&h, @as(u8, 1));
            std.hash.autoHash(&h, m.panels.items[pi].id);
            return h.final();
        },
        .space => |si| if (si < m.spaces.items.len and m.spaces.items[si].id != .none) {
            std.hash.autoHash(&h, @as(u8, 2));
            std.hash.autoHash(&h, m.spaces.items[si].id);
            return h.final();
        },
        .region => |r| if (regionId(r.parent, r.region)) |rid| {
            std.hash.autoHash(&h, @as(u8, 3));
            std.hash.autoHash(&h, rid);
            return h.final();
        },
        .row => |r| if (regionId(r.parent, r.region)) |rid| {
            std.hash.autoHash(&h, @as(u8, 4));
            std.hash.autoHash(&h, rid);
            std.hash.autoHash(&h, r.row);
            return h.final();
        },
        else => {},
    }
    return ctx.key();
}

fn regionId(p: Parent, region: usize) ?layout.model.ObjectId {
    if (!doc.state.model.hasParent(p)) return null;
    const rs = doc.state.model.regionsIn(p);
    if (region >= rs.len or rs[region].id == .none) return null;
    return rs[region].id;
}

/// How a node starts before anything is said of it: the current part with
/// its worksheet, canvas and frames open; everything in them closed.
fn foldDefault(ctx: app.Context) bool {
    return switch (ctx) {
        .file => tree_part_current,
        // The space types open, their named spaces listed (the owner,
        // 2026-12-15); what those hold closed.
        .canvases, .sketches, .sheets, .flows, .plans, .worksheet, .space => true,
        else => false,
    };
}

/// Whether node `fkey` at `depth` is open: the latest word said of it or of
/// a branch it lies in, else its default.
fn foldOpen(fkey: u64, depth: usize, default: bool) bool {
    var open = default;
    var at: u64 = 0;
    if (doc.state.expanded.get(fkey)) |f| if (f.at > 0) {
        open = f.open;
        at = f.at;
    };
    for (tree_chain[0..@min(depth, tree_chain.len)]) |k| {
        if (k == 0) continue;
        const f = doc.state.expanded.get(k) orelse continue;
        if (f.branch_at > at) {
            open = f.branch_open;
            at = f.branch_at;
        }
    }
    return open;
}

/// Node `fkey` opened or closed by the user, with its branch too when
/// `branch`.
fn setFold(fkey: u64, open: bool, branch: bool) void {
    fold_clock += 1;
    const gop = doc.state.expanded.getOrPut(doc.state.gpa, fkey) catch return;
    if (!gop.found_existing) gop.value_ptr.* = .{};
    gop.value_ptr.open = open;
    gop.value_ptr.at = fold_clock;
    if (branch) {
        gop.value_ptr.branch_open = open;
        gop.value_ptr.branch_at = fold_clock;
    }
    redraw.ask();
}

/// The fold keys of the Browser nodes the context lies inside (in the
/// current part), outermost first.
fn selPath(buf: []u64) []u64 {
    var n: usize = 0;
    const add = struct {
        fn f(b: []u64, len: *usize, c: app.Context) void {
            if (len.* < b.len) {
                b[len.*] = foldKey(c);
                len.* += 1;
            }
        }
    }.f;
    add(buf, &n, .file);
    const m = &doc.state.model;
    const ParentPath = struct {
        pub fn of(b: []u64, len: *usize, p: Parent) void {
            const mm = &doc.state.model;
            if (!mm.hasParent(p)) return;
            add(b, len, .canvases);
            switch (p) {
                .space => |si| add(b, len, .{ .space = si }),
                .panel => |pi| {
                    if (mm.spaceIndex(layout.model.refId(mm.panels.items[pi].space))) |si| add(b, len, .{ .space = si });
                    add(b, len, .{ .panel = pi });
                },
            }
        }
    };
    switch (doc.state.context) {
        .tile => |t| if (app.findTile(t)) |f| {
            ParentPath.of(buf, &n, f.parent);
            add(buf, &n, .{ .region = .{ .parent = f.parent, .region = f.tile.region } });
            add(buf, &n, .{ .row = .{ .parent = f.parent, .region = f.tile.region, .row = f.tile.row } });
        },
        .row => |r| {
            ParentPath.of(buf, &n, r.parent);
            add(buf, &n, .{ .region = .{ .parent = r.parent, .region = r.region } });
        },
        .region => |r| ParentPath.of(buf, &n, r.parent),
        .grid => |g| ParentPath.of(buf, &n, g.parent),
        .panel => |pi| if (pi < m.panels.items.len) {
            add(buf, &n, .canvases);
            if (m.spaceIndex(layout.model.refId(m.panels.items[pi].space))) |si| add(buf, &n, .{ .space = si });
        },
        .art => |a| ParentPath.of(buf, &n, .{ .panel = a.panel }),
        .view => |s| for ([_]app.Context{ .canvases, .{ .space = s.space } }) |c| add(buf, &n, c),
        .image => |s| for ([_]app.Context{ .canvases, .{ .space = s.space } }) |c| add(buf, &n, c),
        .figure_place => |s| for ([_]app.Context{ .canvases, .{ .space = s.space } }) |c| add(buf, &n, c),
        .group => |g| {
            for (m.spaces.items, 0..) |sp, si| for (sp.groups.items) |gg| if (gg.id == g) add(buf, &n, .{ .space = si });
            var up = m.parentGroup(g);
            while (up) |u| : (up = m.parentGroup(u)) add(buf, &n, .{ .group = u });
        },
        .prototype => for ([_]app.Context{ .definitions, .prototypes }) |c| add(buf, &n, c),
        .style => for ([_]app.Context{ .definitions, .styles }) |c| add(buf, &n, c),
        .template => for ([_]app.Context{ .definitions, .templates }) |c| add(buf, &n, c),
        .process => for ([_]app.Context{ .definitions, .processes }) |c| add(buf, &n, c),
        .plan => add(buf, &n, .plans),
        .material => for ([_]app.Context{ .definitions, .materials }) |c| add(buf, &n, c),
        .sketch_def => add(buf, &n, .sketches),
        .figure_def => for ([_]app.Context{ .definitions, .figures }) |c| add(buf, &n, c),
        .image_file => for ([_]app.Context{ .definitions, .image_files }) |c| add(buf, &n, c),
        .reference3d => for ([_]app.Context{ .definitions, .references3d }) |c| add(buf, &n, c),
        .constraint => for ([_]app.Context{ .definitions, .constraints }) |c| add(buf, &n, c),
        .flow => add(buf, &n, .flows),
        .sheet => add(buf, &n, .sheets),
        else => {},
    }
    return buf[0..n];
}

/// The context's path this frame (`treeContent` works it out).
var tree_sel_path: [16]u64 = undefined;

var tree_sel_len: usize = 0;

pub fn selPathHas(fkey: u64) bool {
    return std.mem.indexOfScalar(u64, tree_sel_path[0..tree_sel_len], fkey) != null;
}

/// `browser.reveal`: the Browser opened down to the context (the user's
/// own opening, so it stays) and scrolled to it.
pub fn revealInBrowser() void {
    var buf: [16]u64 = undefined;
    for (selPath(&buf)) |k| setFold(k, true, false);
    tree_scroll_due = true;
    if (!app.tree_pane.drawn()) app.applyTab(&app.tree_pane, .toggle);
    redraw.ask();
}

/// `browser.collapse`: every branch of the current part closed, its
/// worksheet, canvas and frames left open (the context's row is then
/// marked where it lies).
pub fn collapseBrowser() void {
    const top = foldKey(.file);
    setFold(top, false, true);
    setFold(top, true, false);
    setFold(foldKey(.canvases), true, false);
    setFold(foldKey(.worksheet), true, false);
    for (0..doc.state.model.spaces.items.len) |si| setFold(foldKey(.{ .space = si }), true, false);
    tree_scroll_due = true;
}

/// A Browser row as drawn this frame (the current part's), for its keys.
const TreeRow = struct { ctx: app.Context, fkey: u64, depth: usize, has_children: bool, open: bool, match: bool };

pub var tree_rows: std.ArrayList(TreeRow) = .empty;

/// The context last seen by the Browser: when it changes, the Browser
/// scrolls just enough to show its row (or the closed row holding it).
var tree_seen: ?app.Context = null;

var tree_scroll_due = false;

/// The Browser's body, which takes the keyboard after a choice in it.
var tree_box_id: ?dvui.Id = null;

pub fn browserFocused() bool {
    const id = tree_box_id orelse return false;
    return dvui.focusedWidgetId() == id;
}

fn focusBrowser() void {
    if (tree_box_id) |id| dvui.focusWidget(id, null, null);
}

/// The Browser's filter: rows whose names hold it, with the rows they lie
/// in; what showed last frame says which rows hold a match.
var tree_filter_buf: [64]u8 = undefined;

var tree_filter_len: usize = 0;

var tree_filter_seen: std.AutoHashMapUnmanaged(u64, void) = .empty;

var tree_filter_next: std.AutoHashMapUnmanaged(u64, void) = .empty;

fn treeFilter() []const u8 {
    return tree_filter_buf[0..tree_filter_len];
}

/// The row the Browser's keys start from: the context's, else the closed
/// row holding it.
fn browserCurrent() ?usize {
    for (tree_rows.items, 0..) |r, i| if (r.ctx.eql(doc.state.context)) return i;
    for (tree_rows.items, 0..) |r, i| if (r.has_children and !r.open and selPathHas(r.fkey)) return i;
    return null;
}

/// A Browser key: whether it was one, done.
pub fn browserKey(e: *dvui.Event) bool {
    if (e.handled or !browserFocused()) return false;
    const inv = keymap.match1(e, kmode("browser")) orelse return false;
    return browserAction(inv);
}

fn browserAction(inv: keymap.Invocation) bool {
    const rows = tree_rows.items;
    if (inv.action == kact("browser.leave")) {
        app.canvas_focus_next = true;
        redraw.ask();
        return true;
    }
    if (inv.action == kact("browser.collapse")) {
        collapseBrowser();
        return true;
    }
    if (inv.action != kact("browser.move") or rows.len == 0) return false;
    const cur = browserCurrent();
    const to: ?usize = switch (inv.arg) {
        // Up, down.
        0 => if (cur) |c| (if (c > 0) c - 1 else c) else rows.len - 1,
        1 => if (cur) |c| @min(c + 1, rows.len - 1) else 0,
        // Right: a closed row opens; an open one steps in.
        2 => blk: {
            const c = cur orelse break :blk 0;
            const r = rows[c];
            if (!r.has_children) break :blk null;
            if (!r.open) {
                setFold(r.fkey, true, false);
                break :blk null;
            }
            break :blk if (c + 1 < rows.len and rows[c + 1].depth > r.depth) c + 1 else null;
        },
        // Left: an open row closes; a closed one steps out to its parent.
        3 => blk: {
            const c = cur orelse break :blk 0;
            const r = rows[c];
            if (r.has_children and r.open and !(tree_filter_len > 0)) {
                setFold(r.fkey, false, false);
                break :blk null;
            }
            var k = c;
            while (k > 0) {
                k -= 1;
                if (rows[k].depth < r.depth) break :blk k;
            }
            break :blk null;
        },
        4 => 0,
        5 => rows.len - 1,
        else => null,
    };
    if (to) |t| {
        chooseInBrowser(rows[t].ctx);
        tree_scroll_due = true;
    }
    redraw.ask();
    return true;
}
