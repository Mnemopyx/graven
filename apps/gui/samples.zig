const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const Parent = layout.model.Parent;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const skl = layout.model.sketch_;
const manufacture_view = @import("manufacture_view.zig");
const app = @import("main.zig");
const files = @import("files.zig");
const sheet_view = @import("sheet/root.zig");
const gen_objects = @import("gen_objects.zig");
const ref_planes = @import("view3d/ref_planes.zig");
const browser_pane = @import("browser_pane.zig");
const doc = @import("doc.zig");
const builtin = @import("builtin");
const icons = @import("icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("i18n.zig");
const camera3d = @import("view3d/camera3d.zig");
const samples = @import("samples.zig");
const style_props = @import("style_props.zig");
const Boundary = geom.path.Path;
const strokefont = geom.strokefont;
const SkTool = @import("sketch/tools.zig").SkTool;
const canvas_tracks = @import("canvas/tracks.zig");
const canvas_pointer = @import("canvas/pointer.zig");
const canvas_grids = @import("canvas/grids.zig");
const canvas_dims = @import("canvas/dims.zig");
const flow_view = @import("flow/root.zig");
const tools = @import("graven_tools");
const sketch_run = @import("sketch/run.zig");
const sketch_session = @import("sketch/session.zig");
const sketch_tools = @import("sketch/tools.zig");
const sketch_select = @import("sketch/select.zig");
const canvas_images = @import("canvas/images.zig");
const canvas_arrays = @import("canvas/arrays.zig");
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// A sketch (a round hole and a slanted slot) projected from the chosen
/// generated object's front, a second like it placed behind it; the mode
/// GRAVEN_PROJECT names: `through` (this object only, what it removes
/// kept in its own colour; stopped by the one behind), `through-all`,
/// `single-wall`, `first-hit` (1 deep), `follow` (1 deep), `follow-out`
/// (built out 1).
pub fn projectionSample(how: []const u8) void {
    const gid = switch (doc.state.context) {
        .generated => |id| id,
        else => return,
    };
    const g = (doc.state.model.generatedPtr(gid) orelse return).*;
    const si = gen_objects.spaceOfGenerated(gid) orelse return;
    const gc = gen_objects.genCache(g) orelse return;
    const b = gen_objects.genBox3(gc);
    // For the tool the sketch is about its origin (where the click puts it).
    const mid = if (std.mem.eql(u8, how, "tool")) 0 else (b.lo[2] + b.hi[2]) / 2;
    _ = app.act(.addGenerated, .{ si, doc.state.model.nameOf(g), g.extension, g.operation, g.args, geom.Point{ .x = g.at.x, .y = g.at.y + (b.hi[1] - b.lo[1]) + 8 } }) catch {};
    const idx = app.act(.addSketchSpace, .{"Front cut"}) catch return;
    _ = app.act(.editSketch, .{ idx, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = if (mid == 0) -6 else -9, .y = mid }, .r = 4.5 } } }) catch return;
    _ = app.act(.editSketch, .{ idx, layout.model.SketchEdit{ .slot = .{ .c0 = .{ .x = if (mid == 0) 2 else 4, .y = mid + 3 }, .c1 = .{ .x = if (mid == 0) 10 else 12, .y = mid - 3 }, .r = 2.5 } } }) catch return;
    // `tool`: no projection; the sketch left for the tool (5 in 3D).
    if (std.mem.eql(u8, how, "tool")) return;
    // `plane`: a reference plane stood upright across both bins, along y,
    // then (once their depth is built) a new sketch with its section as
    // external geometry.
    // `plane-props`: the same plane chosen, its Properties shown.
    if (std.mem.eql(u8, how, "plane") or std.mem.eql(u8, how, "plane-props")) {
        const rp: layout.model.RefPlane = .{ .place = layout.model.standing(.{ g.at.x + (b.lo[0] + b.hi[0]) / 2, g.at.y + (b.hi[1] - b.lo[1]) / 2 + 4, (b.lo[2] + b.hi[2]) / 2 }, .{ 0, 1, 0 }, .{ 0, 0, 1 }), .size = 40 };
        const id = app.act(.addRefPlane, .{ si, rp }) catch return;
        doc.state.context = .{ .ref_plane = id };
        if (std.mem.eql(u8, how, "plane")) ref_planes.pending_section = id;
        return;
    }
    const sk = doc.state.model.sketches.items[idx].id;
    const gc2 = gen_objects.genCache(g) orelse return;
    var p = gen_objects.projectionOn(sk, .front, g, gc2, .through);
    p.keep = gen_objects.kept_colour;
    if (std.mem.eql(u8, how, "through-all")) {
        p.targets = &.{};
    } else if (std.mem.eql(u8, how, "single-wall")) {
        p.mode = .single_wall;
    } else if (std.mem.eql(u8, how, "first-hit")) {
        p.mode = .first_hit;
        p.depth = layout.model.measure.mm(1);
    } else if (std.mem.eql(u8, how, "follow") or std.mem.eql(u8, how, "follow-out")) {
        p.mode = .follow;
        p.depth = layout.model.measure.mm(1);
        p.raise = std.mem.eql(u8, how, "follow-out");
    }
    if (p.mode != .through) p.targets = &.{};
    _ = app.act(.addProjection, .{ si, p }) catch |e| std.log.warn("projection: {s}", .{@errorName(e)});
}

/// The canvas: the worksheet at true proportions, with every panel on it.
/// Wheel zooms about the pointer and dragging pans. With the select tool a
/// click makes a tile, panel or the worksheet the context; with the add
/// panel tool a drag draws out a new panel. The context is outlined.
/// `GRAVEN_SAMPLE=sketch-space`: a new sketch in its own space, made on
/// the first frame (once the views are set up).
pub var sample_sketch_space = false;

pub var sample_keycap_sketch = false;

pub var sample_keycap_tile = false;

pub var sample_objects = false;

pub var sample_tessellation = false;

pub var sample_dial = false;

/// GRAVEN_SAMPLE=round-rect: two round-rects in a new sketch, one about
/// its centre, one by two corners, its corner radius
/// applied as 6 mm; the first chosen, so Properties shows its parameters.
pub var sample_round_rect = false;

/// GRAVEN_SAMPLE=slots: a slot, held level, and arc slots with round and
/// flat ends in a new sketch, as their tools make them; the slot chosen.
pub var sample_slots = false;

pub var sample_builder = false;

/// GRAVEN_SAMPLE=fillets: a plate of four dimensioned edges, a corner
/// filleted and one chamfered (the corners kept, their dimensions on
/// them), and a rectangle (a library object) with a corner filleted; the
/// first fillet chosen. `GRAVEN_FILLET_TOOL=fillet` or `chamfer` then
/// leaves that tool on, its corner clicked (the plate's top left), the
/// pointer's size previewed.
pub var sample_fillets = false;

/// GRAVEN_SAMPLE=symmetry: half a bracket and a hole beside a line, to
/// mirror; half a snowflake's arm above a centre point, to repeat round it.
/// The bracket chosen, the Mirror tool on.
pub var sample_symmetry = false;

pub fn loadSymmetrySample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const P = geom.Point;
    const seg = struct {
        fn f(a: P, b: P) ?u32 {
            return sketch_session.skEdit(.{ .segment = .{ .a = a, .b = b } });
        }
    }.f;
    const axis = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = -50, .y = -30 }, .b = .{ .x = -50, .y = 35 }, .construction = true } }) orelse return;
    var chosen: [4]?u32 = .{
        seg(.{ .x = -50, .y = 25 }, .{ .x = -75, .y = 25 }),
        seg(.{ .x = -75, .y = 25 }, .{ .x = -85, .y = 10 }),
        seg(.{ .x = -85, .y = 10 }, .{ .x = -50, .y = -15 }),
        sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = -70, .y = 12 }, .r = 5 } }),
    };
    // Its corners joined, its ends on the line.
    for (0..2) |i| _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = chosen[i] orelse return, .role = .end }, .{ .geom = chosen[i + 1] orelse return, .role = .start } } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = .{ .geom = chosen[0].?, .role = .start }, .on = axis } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = .{ .geom = chosen[2].?, .role = .end }, .on = axis } } } });
    _ = sketch_session.skEdit(.{ .point = .{ .at = .{ .x = 45, .y = 0 }, .construction = true } });
    _ = seg(.{ .x = 45, .y = 8 }, .{ .x = 45, .y = 32 });
    _ = seg(.{ .x = 45, .y = 24 }, .{ .x = 52, .y = 30 });
    _ = seg(.{ .x = 45, .y = 16 }, .{ .x = 54, .y = 22 });
    // A plate with rounded ends, and a hole, to offset.
    _ = sketch_session.skEdit(.{ .slot = .{ .c0 = .{ .x = -10, .y = -45 }, .c1 = .{ .x = 30, .y = -45 }, .r = 10 } });
    doc.sk_sel.clearRetainingCapacity();
    for (&chosen) |g| if (g) |x| doc.sk_sel.append(doc.state.gpa, .{ .curve = x }) catch {};
    sketch_tools.skChooseTool(.mirror);
}

/// GRAVEN_SAMPLE=trim: curves to trim and extend: a rectangle with a
/// circle over its corner, a dimensioned line crossed by another, a line
/// and an arc short of what is ahead of them; the Trim tool on.
pub var sample_sketch_text = false;
pub var sample_trim = false;

pub var sample_sketch_transforms = false;

/// GRAVEN_SAMPLE=arcs: arcs as library objects in a new sketch: one by its
/// centre (its end then applied as 200°), one through three points, and a
/// line with a tangent arc leaving its end; the first arc chosen, so
/// Properties shows its radius, start and end.
pub var sample_arcs = false;

pub var sample_circles = false;

pub var sample_ellipses = false;

pub var sample_bezier = false;

pub var sample_sigils = false;
pub var sample_wires = false;

pub var sample_texts = false;

/// An example opened, here and now: a sample is made in it next.
pub fn openNow(path: []const u8) void {
    app.openExample(path);
    files.finish();
}

/// GRAVEN_SAMPLE=connections: the sketch panel sample with a second
/// connection, its end free, a dot at its end.
pub var sample_connections = false;

/// GRAVEN_SAMPLE=sketch-fab: the sketch panel with a solid fill and fabrication layers.
pub var sample_fab = false;

/// GRAVEN_SAMPLE=interface: the PC keyboard example with an interface
/// sheet, some of its German column filled in and shown: the interface's
/// labels from a sheet.
pub fn loadInterfaceSample() void {
    openNow("examples/pc-keyboard.gnf");
    sheet_view.makeInterfaceSheet();
    const id = doc.state.model.sheets.items[doc.state.model.sheets.items.len - 1].id;
    const de = [_][2][]const u8{
        .{ "menu.file", "Datei" },                                  .{ "menu.edit", "Bearbeiten" },
        .{ "menu.text", "Text" },                                   .{ "menu.view", "Ansicht" },
        .{ "menu.file.new", "Neues Teil" },
        .{ "menu.file.open", "Öffnen…" },
        .{ "menu.file.save", "Speichern" },
        .{ "menu.file.save-as", "Speichern unter…" },
        .{ "menu.file.quit", "Beenden" },
        .{ "tool.constrain", "Bemaßen" },
        .{ "tool.new-sketch", "Neue Skizze" },
        .{ "sheets.make-interface-sheet", "Oberflächenblatt anlegen" },
        .{ "sheet.cell.insert-rows", "Zeilen einfügen" },
        .{ "sheet.cell.delete-rows", "Zeilen löschen" },
        .{ "sheet.open-it-beside-the-canvas", "Neben der Leinwand öffnen" },
        .{ "sheet.remove-sheet", "Blatt entfernen" },
    };
    const sh = doc.state.model.sheets.items[doc.state.model.sheets.items.len - 1].*;
    for (de) |pair| for (0..sh.gridRows()) |ri| if (std.mem.eql(u8, sh.rowName(ri), pair[0])) {
        _ = app.act(.setSheetCell, .{ id, ri, 2, pair[1] }) catch {};
    };
    _ = app.act(.setSheetShown, .{ id, @as(usize, 2) }) catch {};
}

// Digraphs ----------------------------------------------------------------
//
// Ctrl+K, then two characters, types the character they stand for
// (digraphs.zig): in canvas text and the toolkit's fields alike, because
// the typed text is changed before anything reads it. Text is being typed
// where the last frame asked for text input (`text_wanted`, its place).

pub fn loadDeckSample() void {
    const style = app.labelStyle() catch return;
    app.starwardFace(style, "Medium");
    const card = app.act(.addPrototype, .{"Card", layout.model.PrototypeSpec{
        .unit = 63,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{1},
        .heights = &.{88.0 / 63.0},
        .body_inset = .all(1.5),
        .face_inset = .all(4),
        .tracks = &.{
            .{ .name = "title", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .bottom = layout.model.measure.mm(66) } } },
            .{ .name = "value", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(66) } } },
        },
    }}) catch return;
    // Their art (the placeholder terrains): a picture slot named "art" on
    // the card, between its title and its value, covering its window; the
    // build sheet then has a column of images by that name.
    var first_image: layout.model.ObjectId = .none;
    for ([_][]const u8{ "Desert", "Mountains", "Field", "Pasture", "Hills", "Forest" }) |n| {
        var pb: [96]u8 = undefined;
        _ = canvas_images.importImageNow(std.fmt.bufPrint(&pb, "examples/terrain/{s}.png", .{n}) catch continue);
        if (first_image == .none) if (doc.state.model.imageFileByName(n)) |ii| {
            first_image = doc.state.model.image_files.items[ii].id;
        };
    }
    const space_before = doc.state.model.spaces.items.len;
    if (first_image != .none) _ = app.act(.addPictureSlot, .{ card, "art", first_image, layout.model.Sides{ .left = layout.model.measure.mm(5.5), .right = layout.model.measure.mm(5.5), .top = layout.model.measure.mm(17.5), .bottom = layout.model.measure.mm(17.5) }, skl.library.Fit.cover }) catch {};
    // The card's face sketch has a space of its own: the canvas stays shown.
    if (doc.state.model.spaces.items.len > space_before) doc.state.context = .{ .space = 0 };
    const id = sheet_view.startBuildSheet(card, 4) orelse return;
    const si = doc.state.model.sheetIndex(id) orelse return;
    const cols = doc.state.model.sheets.items[si];
    const Col = struct {
        pub fn of(sh: *const layout.model.LegendSheet, name: []const u8) ?usize {
            for (0..sh.gridCols()) |k| if (std.mem.eql(u8, sh.colName(k), name)) return k;
            return null;
        }
    };
    const deck = [_][4][]const u8{
        .{ "Solar flare", "Pay 50", "2", "Desert" },
        .{ "Meteor shower", "Pay 100", "1", "Mountains" },
        .{ "Supply drop", "Collect 150", "2", "Field" },
        .{ "Clear skies", "Go to Launch Pad", "1", "Pasture" },
        .{ "Signal lost", "Miss a turn", "2", "Hills" },
        .{ "Gravity assist", "Move ahead 3", "1", "Forest" },
        // One that names nothing yet, flagged.
        .{ "Asteroid claim", "Collect 200", "1", "Nebula" },
    };
    for (deck, 1..) |row, k| {
        if (k > 1) _ = app.act(.addSheetRow, .{ id, null, row[0] }) catch return;
        _ = app.act(.setSheetCell, .{ id, k, 0, row[0] }) catch {};
        if (Col.of(cols, "title")) |c| _ = app.act(.setSheetCell, .{ id, k, c, row[0] }) catch {};
        if (Col.of(cols, "value")) |c| _ = app.act(.setSheetCell, .{ id, k, c, row[1] }) catch {};
        if (Col.of(cols, "Quantity")) |c| _ = app.act(.setSheetCell, .{ id, k, c, row[2] }) catch {};
        if (Col.of(cols, "art")) |c| _ = app.act(.setSheetCell, .{ id, k, c, row[3] }) catch {};
    }
    doc.state.context = .{ .sheet = id };
    // The cards in view: four rows of three below the region's top left.
    doc.state.view.fit = .{ .x0 = -10, .y0 = -4 * 88 - 10, .x1 = 3 * 63 + 10, .y1 = 10 };
    // GRAVEN_SKETCH_EDIT=1: the card's face sketch being edited, its
    // picture chosen.
    if (platform.env("GRAVEN_SKETCH_EDIT") != null) if (doc.state.model.proto(card).sketch) |ps| {
        doc.sample_edit_home = doc.state.model.homeOf(layout.model.refId(ps.from));
        sample_pick_picture = true;
    };
}

pub fn loadDeedsSample() void {
    const style = app.labelStyle() catch return;
    app.starwardFace(style, "Medium");
    const white: layout.art.Color = .{ .r = 255, .g = 255, .b = 255 };
    const band: []const layout.model.ColourSlot = &.{
        .{ .name = "band", .color = .{ .r = 0x46, .g = 0x82, .b = 0xb4 } },
        .{ .name = "ink", .color = white },
    };
    const deed = app.act(.addPrototype, .{"Deed", layout.model.PrototypeSpec{
        .unit = 63,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{1},
        .heights = &.{88.0 / 63.0},
        .body_inset = .all(1.5),
        .face_inset = .all(4),
        .colours = band,
        .tracks = &.{
            .{ .name = "title", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .bottom = layout.model.measure.mm(66) } }, .colour_slot = "ink" },
        },
    }}) catch return;
    // Its rents as a table (plan 4): a label on every deed, each value
    // from the deed's row of the sheet by its cell's name.
    const rent_names = [_][]const u8{ "", "rent", "", "1 dome", "", "2 domes", "", "3 domes", "", "4 domes", "", "tower" };
    const rent_labels = [_][]const u8{ "Rent", "With 1 dome", "With 2 domes", "With 3 domes", "With 4 domes", "With a tower" };
    const rents = app.act(.addPrototypeTable, .{ deed, "Rents", layout.model.Sides{ .left = layout.model.measure.mm(2), .right = layout.model.measure.mm(2), .top = layout.model.measure.mm(18), .bottom = layout.model.measure.mm(4) }, @as([]const layout.model.TableColumn, &.{ .{}, .{ .width = 14 } }), @as(u32, 6), style, @as([]const []const u8, &rent_names), browser_pane.tablePen() }) catch return;
    for (doc.state.model.proto(deed).tracks.items) |tt| {
        const cell = tt.cell orelse continue;
        if (cell.table != rents or cell.col != 0) continue;
        var next = tt.*;
        next.text = rent_labels[cell.row];
        _ = app.act(.setPrototypeTrack, .{ deed, tt.id, next }) catch {};
    }
    {
        var t = doc.state.model.proto(deed).tables[0];
        t.rules = .{ .header = true, .rows = false, .frame = false };
        _ = app.act(.setPrototypeTable, .{ deed, rents, t }) catch {};
    }
    const station = app.act(.addPrototype, .{"Station", layout.model.PrototypeSpec{
        .unit = 63,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{1},
        .heights = &.{88.0 / 63.0},
        .body_inset = .all(1.5),
        .face_inset = .all(4),
        .colours = band,
        .tracks = &.{
            .{ .name = "title", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(66) } }, .colour_slot = "ink" },
            .{ .name = "rent", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .bottom = layout.model.measure.mm(18) } }, .colour_slot = "band" },
        },
    }}) catch return;
    const spaces = doc.state.model.spaces.items.len;
    // A back face for every deed (plan 5): the game's name over a field in
    // the deed's colour group.
    for ([_]layout.model.PrototypeId{ deed, station }, [_][]const u8{ "Title deed", "Launch station" }) |front, kind| {
        const back = app.act(.addBackFace, .{front}) catch continue;
        _ = app.act(.setPrototypeColours, .{ back, band }) catch {};
        _ = app.act(.addColourArea, .{ back, "band", layout.model.Sides{ .left = layout.model.measure.mm(5.5), .right = layout.model.measure.mm(5.5), .top = layout.model.measure.mm(5.5), .bottom = layout.model.measure.mm(5.5) } }) catch {};
        _ = app.act(.addPrototypeTrack, .{ back, layout.model.TileTrack{ .name = "back name", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .left = layout.model.measure.mm(4), .right = layout.model.measure.mm(4), .top = layout.model.measure.mm(30), .bottom = layout.model.measure.mm(30) } }, .colour_slot = "ink", .text = "STARWARD ESTATES" } }) catch {};
        _ = app.act(.addPrototypeTrack, .{ back, layout.model.TileTrack{ .name = "back kind", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .left = layout.model.measure.mm(4), .right = layout.model.measure.mm(4), .top = layout.model.measure.mm(42), .bottom = layout.model.measure.mm(20) } }, .colour_slot = "ink", .text = kind } }) catch {};
    }
    _ = app.act(.addColourArea, .{ deed, "band", layout.model.Sides{ .left = layout.model.measure.mm(5.5), .right = layout.model.measure.mm(5.5), .top = layout.model.measure.mm(5.5), .bottom = layout.model.measure.mm(68.5) } }) catch {};
    _ = app.act(.addColourArea, .{ station, "band", layout.model.Sides{ .left = layout.model.measure.mm(5.5), .right = layout.model.measure.mm(5.5), .top = layout.model.measure.mm(68.5), .bottom = layout.model.measure.mm(5.5) } }) catch {};
    // The faces' sketches have spaces of their own: the canvas stays shown.
    if (doc.state.model.spaces.items.len > spaces) doc.state.context = .{ .space = 0 };
    const id = sheet_view.startBuildSheet(deed, 3) orelse return;
    _ = app.act(.addSheetColumn, .{ id, null, "design" }) catch {};
    const si = doc.state.model.sheetIndex(id) orelse return;
    const design = doc.state.model.sheets.items[si].gridCols() - 1;
    _ = app.act(.setSheetColumnMeasure, .{ id, design, layout.model.ColumnMeasure{ .kind = .reference, .of = .prototype } }) catch {};
    const Col = struct {
        pub fn of(sid: layout.model.ObjectId, name: []const u8) ?usize {
            const k = doc.state.model.sheetIndex(sid) orelse return null;
            for (0..doc.state.model.sheets.items[k].gridCols()) |j| if (std.mem.eql(u8, doc.state.model.sheets.items[k].colName(j), name)) return j;
            return null;
        }
    };
    _ = app.act(.addSheetColumn, .{ id, null, "price" }) catch {};
    const ar = dvui.currentWindow().arena();
    for (app.starward_deeds, 1..) |d, k| {
        if (k > 1) _ = app.act(.addSheetRow, .{ id, null, d.name }) catch return;
        _ = app.act(.setSheetCell, .{ id, k, 0, d.name }) catch {};
        if (Col.of(id, "title")) |c| _ = app.act(.setSheetCell, .{ id, k, c, d.name }) catch {};
        if (Col.of(id, "price")) |c| _ = app.act(.setSheetCell, .{ id, k, c, std.fmt.allocPrint(ar, "{d} cr", .{d.price}) catch "" }) catch {};
        const v = d.rents();
        const value_cols = [_][]const u8{ "rent", "1 dome", "2 domes", "3 domes", "4 domes", "tower" };
        for (value_cols, v) |name, x| if (Col.of(id, name)) |c| {
            _ = app.act(.setSheetCell, .{ id, k, c, if (x == 0) "" else std.fmt.allocPrint(ar, "{d}", .{x}) catch "" }) catch {};
        };
        if (Col.of(id, "band")) |c| _ = app.act(.setSheetCell, .{ id, k, c, d.band }) catch {};
        if (Col.of(id, "ink")) |c| _ = app.act(.setSheetCell, .{ id, k, c, d.ink() }) catch {};
        if (d.station) _ = app.act(.setSheetCell, .{ id, k, design, "Station" }) catch {};
    }
    // A price list beside the deck: a canvas table mirroring the sheet,
    // from its titles to its towers.
    const list = app.act(.addCanvasTable, .{ Parent{ .space = doc.shown_space }, "Price list", geom.Point{ .x = 205, .y = 0 }, 150.0, id, style, browser_pane.tablePen() }) catch return;
    if (for (doc.state.model.tablesIn(.{ .space = doc.shown_space })) |ct| {
        if (ct.id == list) break ct;
    } else null) |ct| {
        var t = ct;
        t.source.first_col = 1;
        t.source.cols = 7;
        t.table.columns = &.{ .{ .width = 40 }, .{}, .{}, .{}, .{}, .{}, .{} };
        t.table.rules = .{ .header = true, .rows = true, .frame = true };
        _ = app.act(.setCanvasTable, .{ Parent{ .space = doc.shown_space }, list, t.*, doc.state.model.posOf(ct), doc.state.model.nameOf(ct) }) catch {};
    }
    // A plan printing them on Letter (plan 5): nine to a sheet, cut on a
    // trimmer, backs on the reverse.
    if (app.act(.addProcess, .{layout.model.process.builtin("Generic office inkjet printer").?})) |printer| {
        if (!app.starter_unfinished) _ = app.act(.addPlan, .{manufacture.Plan{
            .name = "Print the deeds",
            .operations = &.{.{ .name = "Print", .process = doc.state.model.refFor(layout.model.Process, printer), .impose = .{ .sheets = &.{doc.state.model.refFor(layout.model.LegendSheet, id)}, .method = .guillotine, .backs = .long_edge } }},
        }}) catch {};
    } else |_| {}
    doc.state.context = .{ .sheet = id };
    doc.state.view.fit = .{ .x0 = -10, .y0 = -8 * 88 - 10, .x1 = 205 + 150 + 10, .y1 = 10 };
}

/// GRAVEN_SAMPLE=board: the deeds (`loadDeedsSample`), then the Starward
/// Estates board (plan 7): a 500 mm square panel, a closed track round
/// it 64 mm deep holding the board's 32 spaces from a build sheet of its
/// own, each lot row naming its deed's row (its title, price and colour
/// read through), the title in the middle.
pub fn loadBoardSample() void {
    // In the guide's project the deeds are a part of their own (their
    // chapter's), whose rows the lots name; the sample alone keeps them
    // in its one part.
    if (!app.starter_unfinished) loadDeedsSample();
    const style = app.labelStyle() catch return;
    app.starwardFace(style, "Medium");
    const space = doc.state.model.spaces.items[doc.shown_space].id;
    const pi = app.act(.placePanel, .{"Board", layout.model.Face{ .space = doc.state.model.refFor(layout.model.Space, space), .w = layout.model.measure.mm(500), .h = layout.model.measure.mm(500) }, .{ .x = 420, .y = -500 }}) catch return;
    const depth = 64.0;
    const band: []const layout.model.ColourSlot = &.{.{ .name = "band", .color = .{ .r = 0x9a, .g = 0xa5, .b = 0xb1 } }};
    const ink: layout.art.Color = .{ .r = 0x1d, .g = 0x1d, .b = 0x1b };
    const lot = app.act(.addPrototype, .{"Board lot", layout.model.PrototypeSpec{
        .unit = depth,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{52.0 / depth},
        .heights = &.{1},
        .body_inset = .all(0),
        .face_inset = .all(2),
        .colours = band,
        .tracks = &.{
            .{ .name = "title", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(18), .bottom = layout.model.measure.mm(30) } }, .colour = ink },
            .{ .name = "price", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(46), .bottom = layout.model.measure.mm(4) } }, .colour = ink },
        },
    }}) catch return;
    _ = app.act(.addColourArea, .{ lot, "band", layout.model.Sides{ .left = layout.model.measure.mm(0.5), .right = layout.model.measure.mm(0.5), .top = layout.model.measure.mm(0.5), .bottom = layout.model.measure.mm(48) } }) catch {};
    const station = app.act(.addPrototype, .{"Board station", layout.model.PrototypeSpec{
        .unit = depth,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{52.0 / depth},
        .heights = &.{1},
        .face_inset = .all(2),
        .colours = band,
        .tracks = &.{
            .{ .name = "title", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(8), .bottom = layout.model.measure.mm(40) } }, .colour = ink },
            .{ .name = "price", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(46), .bottom = layout.model.measure.mm(4) } }, .colour = ink },
        },
    }}) catch return;
    _ = app.act(.addColourArea, .{ station, "band", layout.model.Sides{ .left = layout.model.measure.mm(18), .right = layout.model.measure.mm(18), .top = layout.model.measure.mm(26), .bottom = layout.model.measure.mm(22) } }) catch {};
    const event_band: []const layout.model.ColourSlot = &.{.{ .name = "band", .color = .{ .r = 0x1f, .g = 0x8a, .b = 0x8a } }};
    const event = app.act(.addPrototype, .{"Board event", layout.model.PrototypeSpec{
        .unit = depth,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{52.0 / depth},
        .heights = &.{1},
        .face_inset = .all(2),
        .colours = event_band,
        .tracks = &.{
            .{ .name = "title", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(22), .bottom = layout.model.measure.mm(22) } }, .colour = .{ .r = 255, .g = 255, .b = 255 } },
        },
    }}) catch return;
    _ = app.act(.addColourArea, .{ event, "band", layout.model.Sides{ .left = layout.model.measure.mm(3), .right = layout.model.measure.mm(3), .top = layout.model.measure.mm(16), .bottom = layout.model.measure.mm(16) } }) catch {};
    const corner_band: []const layout.model.ColourSlot = &.{.{ .name = "band", .color = .{ .r = 0xe8, .g = 0x6a, .b = 0x1c } }};
    const corner = app.act(.addPrototype, .{"Board corner", layout.model.PrototypeSpec{
        .unit = depth,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{1},
        .heights = &.{1},
        .face_inset = .all(3),
        .colours = corner_band,
        .tracks = &.{
            .{ .name = "title", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(20), .bottom = layout.model.measure.mm(20) } }, .colour = .{ .r = 255, .g = 255, .b = 255 } },
        },
    }}) catch return;
    _ = app.act(.addColourArea, .{ corner, "band", layout.model.Sides{ .left = layout.model.measure.mm(1), .right = layout.model.measure.mm(1), .top = layout.model.measure.mm(1), .bottom = layout.model.measure.mm(1) } }) catch {};
    const panel = Parent{ .panel = pi };
    const ri = app.act(.addClosedTrack, .{ panel, "Spaces", geom.Point{ .x = 5, .y = 495 }, 490.0, 490.0, lot, layout.model.Ring{ .depth = depth } }) catch return;
    const flow = doc.state.model.trackFlow(panel, ri) orelse return;
    const id = app.act(.addBuildSheet, .{ "Board sheet", lot, flow.id }) catch return;
    _ = app.act(.addSheetColumn, .{ id, null, "deed" }) catch {};
    _ = app.act(.addSheetColumn, .{ id, null, "design" }) catch {};
    const Col = struct {
        pub fn of(sid: layout.model.ObjectId, name: []const u8) ?usize {
            const k = doc.state.model.sheetIndex(sid) orelse return null;
            for (0..doc.state.model.sheets.items[k].gridCols()) |j| if (std.mem.eql(u8, doc.state.model.sheets.items[k].colName(j), name)) return j;
            return null;
        }
    };
    _ = app.act(.setSheetColumnMeasure, .{ id, Col.of(id, "deed").?, layout.model.ColumnMeasure{ .kind = .reference, .of = .row } }) catch {};
    _ = app.act(.setSheetColumnMeasure, .{ id, Col.of(id, "design").?, layout.model.ColumnMeasure{ .kind = .reference, .of = .prototype } }) catch {};
    for (app.starward_board, 1..) |b, k| {
        if (k > 1) _ = app.act(.addSheetRow, .{ id, null, b.key }) catch return;
        _ = app.act(.setSheetCell, .{ id, k, 0, b.key }) catch {};
        if (b.deed.len > 0) _ = app.act(.setSheetCell, .{ id, k, Col.of(id, "deed").?, b.deed }) catch {};
        if (b.title.len > 0) _ = app.act(.setSheetCell, .{ id, k, Col.of(id, "title").?, b.title }) catch {};
        if (!std.mem.eql(u8, b.kind, "Board lot")) _ = app.act(.setSheetCell, .{ id, k, Col.of(id, "design").?, b.kind }) catch {};
    }
    // The game's name in the middle (the guide's board chapter leaves it
    // for the user to draw and fill: plan 13).
    if (!app.starter_unfinished) {
        const big = app.act(.addStyle, .{ "Board title", .{ .cap_height = 16 } }) catch return;
        app.starwardFace(big, "SemiBold");
        const pitch = 24.0;
        const r = app.act(.addTracks, .{ panel, .{ .name = "Title", .origin = .{ .x = 80, .y = 270 }, .style = big, .count = 1, .length = 340.0 / pitch, .pitch = pitch } }) catch return;
        _ = app.act(.setTrackFlow, .{ panel, r, layout.model.Align.centre, @as(f64, 0), @as(f64, 0) }) catch {};
        app.act(.insertRun, .{ panel, r, 0, .{ .style = doc.state.model.refFor(layout.model.TextStyle, big), .content = "STARWARD ESTATES" } }) catch {};
    }
    // Folded in four (plan 8), 4 mm hinges; a plan printing it whole on
    // Letter, tiled, and making it a folding board.
    // The guide's board chapter leaves both for the user (`starter_unfinished`).
    if (!app.starter_unfinished) if (layout.model.Fold.preset(dvui.currentWindow().arena(), .quad, 500, 500, 4)) |f| {
        _ = app.act(.setPanelFolds, .{ pi, f }) catch {};
    } else |_| {};
    const board_id = doc.state.model.panels.items[pi].id;
    if (for (doc.state.model.processes.items) |pr| {
        if (std.mem.eql(u8, pr.profile.name, "Generic office inkjet printer")) break pr.id;
    } else null) |printer| {
        if (!app.starter_unfinished) _ = app.act(.addPlan, .{manufacture.Plan{
            .name = "Make the board",
            .parts = &.{.{ .panel = doc.state.model.refFor(layout.model.Face, board_id), .leaves = true }},
            .operations = &.{.{ .name = "Print", .process = doc.state.model.refFor(layout.model.Process, printer), .impose = .{ .panels = &.{doc.state.model.refFor(layout.model.Face, board_id)}, .join = .overlap } }},
        }}) catch {};
    }
    app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
    doc.state.context = .{ .region = .{ .parent = panel, .region = ri } };
    doc.state.view.fit = .{ .x0 = 410, .y0 = -510, .x1 = 930, .y1 = 10 };
}

/// GRAVEN_SAMPLE=pieces: Starward Estates' playing pieces (plan 9): six
/// rockets from an STL reference, one a player in their colour, and the
/// domes and orbital towers as flat extruded tokens, each from a build
/// sheet; a plan printing them on an FDM printer, laid out on its bed,
/// plates kept to its four filament slots.
pub fn loadPiecesSample() void {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    // The rocket's STL, made into the cache.
    const cache = platform.appDir(ar, .cache) catch return;
    const dir = std.fs.path.join(ar, &.{ cache, "samples" }) catch return;
    std.Io.Dir.cwd().createDirPath(dvui.io, dir) catch {};
    const path = std.fs.path.join(ar, &.{ dir, "starward-rocket.stl" }) catch return;
    if (!app.writeWhole(path, app.rocketStl(ar) catch return)) return;
    const ri = app.act(.addReference3d, .{ "Starward rocket", path, layout.model.Up3d.z }) catch return;
    const rocket_ref = m.references3d.items[ri].id;
    const body: []const layout.model.ColourSlot = &.{.{ .name = "colour", .color = .{ .r = 0xee, .g = 0xec, .b = 0xe6 } }};
    const rocket = app.act(.addPrototype, .{"Rocket", layout.model.PrototypeSpec{
        .unit = 30,
        .widths = &.{1},
        .heights = &.{1},
        .colours = body,
        .solids = &.{.{ .reference = doc.state.model.refFor(layout.model.Reference3d, rocket_ref) }},
    }}) catch return;
    const dome = app.act(.addPrototype, .{"Dome", layout.model.PrototypeSpec{
        .unit = 12,
        .widths = &.{1},
        .heights = &.{1},
        .colours = body,
        .depth = layout.model.measure.mm(7),
    }}) catch return;
    const tower = app.act(.addPrototype, .{"Orbital tower", layout.model.PrototypeSpec{
        .unit = 12,
        .widths = &.{1},
        .heights = &.{2},
        .colours = body,
        .depth = layout.model.measure.mm(10),
    }}) catch return;
    const Col = struct {
        pub fn of(sid: layout.model.ObjectId, name: []const u8) ?usize {
            const k = doc.state.model.sheetIndex(sid) orelse return null;
            for (0..doc.state.model.sheets.items[k].gridCols()) |j| if (std.mem.eql(u8, doc.state.model.sheets.items[k].colName(j), name)) return j;
            return null;
        }
    };
    const Row = struct { name: []const u8, qty: []const u8, colour: []const u8 };
    const players = [_]Row{
        .{ .name = "Red rocket", .qty = "1", .colour = "crimson" },
        .{ .name = "Gold rocket", .qty = "1", .colour = "gold" },
        .{ .name = "Blue rocket", .qty = "1", .colour = "deepskyblue" },
        .{ .name = "Green rocket", .qty = "1", .colour = "seagreen" },
        .{ .name = "Violet rocket", .qty = "1", .colour = "mediumorchid" },
        .{ .name = "Orange rocket", .qty = "1", .colour = "darkorange" },
    };
    var ids: [3]layout.model.ObjectId = undefined;
    const sets = [_]struct { proto: layout.model.PrototypeId, rows: []const Row }{
        .{ .proto = rocket, .rows = &players },
        .{ .proto = dome, .rows = &.{.{ .name = "Domes", .qty = "32", .colour = "seagreen" }} },
        .{ .proto = tower, .rows = &.{.{ .name = "Towers", .qty = "12", .colour = "crimson" }} },
    };
    for (sets, &ids) |set, *sid| {
        const id = sheet_view.startBuildSheet(set.proto, 2) orelse return;
        sid.* = id;
        for (set.rows, 1..) |row, k| {
            if (k > 1) _ = app.act(.addSheetRow, .{ id, null, row.name }) catch return;
            _ = app.act(.setSheetCell, .{ id, k, 0, row.name }) catch {};
            if (Col.of(id, "Quantity")) |c| _ = app.act(.setSheetCell, .{ id, k, c, row.qty }) catch {};
            if (Col.of(id, "colour")) |c| _ = app.act(.setSheetCell, .{ id, k, c, row.colour }) catch {};
        }
    }
    if (app.act(.addProcess, .{layout.model.process.builtin("Generic FDM, 0.4 mm nozzle").?})) |printer| {
        if (!app.starter_unfinished) _ = app.act(.addPlan, .{manufacture.Plan{
            .name = "Print the pieces",
            .operations = &.{.{ .name = "Print", .process = doc.state.model.refFor(layout.model.Process, printer), .bed = .{ .sheets = doc.state.model.refsFor(layout.model.LegendSheet, &ids) catch &.{} } }},
        }}) catch {};
    } else |_| {}
    doc.state.context = .{ .sheet = ids[0] };
}

/// GRAVEN_SAMPLE=rulebook: Starward Estates' rulebook (plan 10): a page
/// layout (140 × 200 mm, a body track, a running head with the article's
/// name and a folio, page fields filled on each page), the rules as one
/// article whose pages are made as the text needs them, its overview of
/// spreads opened, and a plan printing it as a saddle-stitched booklet
/// on A4 (`GRAVEN_PLAN_VIEW=1`: its contact sheets).
pub fn loadRulebookSample() void {
    const m = &doc.state.model;
    const body = app.act(.addStyle, .{ "Rule text", .{ .cap_height = 2.0 } }) catch return;
    app.starwardFace(body, "Regular");
    const head = app.act(.addStyle, .{ "Rule heading", .{ .cap_height = 3.2 } }) catch return;
    app.starwardFace(head, "SemiBold");
    const small = app.act(.addStyle, .{ "Running head", .{ .cap_height = 1.6 } }) catch return;
    app.starwardFace(small, "Medium");
    const li = app.act(.addPageLayout, .{ "Rulebook page", 140.0, 200.0 }) catch return;
    const lp: Parent = .{ .space = li };
    const pitch = 5.0;
    const text = app.act(.addTracks, .{ lp, layout.Model.Tracks{ .name = "Text", .origin = .{ .x = 14, .y = 184 }, .style = body, .count = 33, .length = 112.0 / pitch, .pitch = pitch } }) catch return;
    _ = app.act(.setRegionBody, .{ lp, text, true }) catch {};
    const rh = app.act(.addTracks, .{ lp, layout.Model.Tracks{ .name = "Running head", .origin = .{ .x = 14, .y = 194 }, .kind = .track, .style = small, .count = 1, .length = 112.0 / 4.0, .pitch = 4 } }) catch return;
    m.regionsIn(lp)[rh].alignment = .centre;
    _ = app.act(.insertText, .{ lp, rh, layout.model.FlowPos{ .index = 0 }, "STARWARD ESTATES  ·  {article}", small }) catch {};
    const folio = app.act(.addTracks, .{ lp, layout.Model.Tracks{ .name = "Folio", .origin = .{ .x = 14, .y = 10 }, .kind = .track, .style = small, .count = 1, .length = 112.0 / 4.0, .pitch = 4 } }) catch return;
    m.regionsIn(lp)[folio].alignment = .centre;
    _ = app.act(.insertText, .{ lp, folio, layout.model.FlowPos{ .index = 0 }, "{page}", small }) catch {};
    const flow = app.act(.addFlow, .{"Rules"}) catch return;
    const ai = app.act(.addArticle, .{ "Rules of play", m.spaces.items[li].id, flow }) catch return;
    const id = m.articles.items[ai].id;
    const ar = dvui.currentWindow().arena();
    const pages = m.articlePages(ar, id) catch return;
    if (pages.len == 0) return;
    const p1 = pages[0] orelse return;
    const pp: Parent = .{ .space = p1 };
    var pos: layout.model.FlowPos = .{ .index = 0 };
    for (app.starward_rules, 0..) |sec, k| {
        if (k > 0) pos = app.act(.breakAt, .{ pp, 0, pos, true }) catch return;
        pos = app.act(.insertText, .{ pp, 0, pos, sec[0], head }) catch return;
        pos = app.act(.breakAt, .{ pp, 0, pos, true }) catch return;
        pos = app.act(.insertText, .{ pp, 0, pos, sec[1], body }) catch return;
    }
    if (app.act(.addProcess, .{layout.model.process.builtin("Generic office inkjet printer").?})) |printer| {
        if (!app.starter_unfinished) _ = app.act(.addPlan, .{manufacture.Plan{
            .name = "Print the rulebook",
            .operations = &.{.{ .name = "Print", .process = doc.state.model.refFor(layout.model.Process, printer), .impose = .{ .article = doc.state.model.refFor(layout.model.Article, id), .media = .{ .name = "A4", .w = layout.model.measure.mm(210), .h = layout.model.measure.mm(297) }, .landscape = true, .backs = .short_edge } }},
        }}) catch {};
    } else |_| {}
    if (m.overviewOf(id)) |ov| {
        doc.shown_space = ov;
        doc.state.context = .{ .space = ov };
    }
}

pub fn loadDialSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    const r = doc.sketch_edit orelse return;
    const pi = std.math.pi;
    const Made = struct {
        fn obj(g: ?u32) ?skl.GroupId {
            const it = sketch_session.skItem() orelse return null;
            return skl.composite.objectOf(it.sketch, g orelse return null);
        }
    };
    const clock = Made.obj(sketch_session.skEdit(.{ .dial = .{ .c = .{ .x = -35, .y = 0 }, .radii = tools.dialRadii(30), .t = .{ pi / 2.0, pi / 2.0 - 2 * pi }, .large = 12, .small = 4 } })) orelse return;
    const gauge = Made.obj(sketch_session.skEdit(.{ .dial = .{ .c = .{ .x = 40, .y = 0 }, .radii = .{ 30, 25, 27.5, 20 }, .t = .{ 1.25 * pi, 1.25 * pi - 1.5 * pi }, .large = 10, .small = 1 } })) orelse return;
    // A text sheet of the labels, a row each: its default column the
    // hours, a second the gauge's percentages.
    var rows: [24][]const u8 = undefined;
    for (0..12) |k| {
        rows[2 * k] = std.fmt.allocPrint(dvui.currentWindow().arena(), "Hour {d}", .{k + 1}) catch return;
        rows[2 * k + 1] = std.fmt.allocPrint(dvui.currentWindow().arena(), "{d}", .{if (k == 0) 12 else k}) catch return;
    }
    const langs = [_][]const u8{"Percent"};
    const sheet = app.act(.makeRowsSheet, .{ "Dial labels", &langs, &rows }) catch return;
    for (0..11) |k| {
        var b: [16]u8 = undefined;
        _ = app.act(.setSheetCell, .{ sheet, k + 1, 2, std.fmt.bufPrint(&b, "{d}", .{k * 10}) catch "" }) catch {};
    }
    const style = app.labelStyleIn(null) catch return;
    const pitch = canvas_arrays.styleLinePitch(style) orelse canvas_arrays.styleLinePitch(null) orelse 4;
    _ = app.act(.setDialLabels, .{ r.sketch, clock, sheet, 1, style, pitch, 3 * pitch }) catch {};
    _ = app.act(.setDialLabels, .{ r.sketch, gauge, sheet, 2, style, 0.8 * pitch, 2.4 * pitch }) catch {};
    _ = app.act(.setDialOrientation, .{ r.sketch, gauge, false, 0 }) catch {};
    if (sketch_session.skItem()) |it| sketch_select.skSelectObject(it.sketch, gauge, false, null);
}

pub fn loadRoundRectSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const lib = skl.library;
    const a = sketch_session.skEdit(.{ .round_rect = .{ .variant = .centre, .b = lib.roundRectBox(.centre, .{ .x = -30, .y = 0 }, .{ .x = -5, .y = 15 }) } }) orelse return;
    const b = sketch_session.skEdit(.{ .round_rect = .{ .variant = .corners, .b = .{ .x0 = 10, .y0 = -12, .x1 = 50, .y1 = 18 } } }) orelse return;
    const it = sketch_session.skItem() orelse return;
    const oa = skl.composite.objectOf(it.sketch, a) orelse return;
    const ob = skl.composite.objectOf(it.sketch, b) orelse return;
    if ((it.sketch.groups.get(ob) catch return).paramNamed("r")) |p| _ = sketch_session.skEdit(.{ .param_apply = .{ .object = ob, .param = p.id, .value = 6 } });
    if (sketch_session.skItem()) |now| sketch_select.skSelectObject(now.sketch, oa, false, null);
}

/// GRAVEN_SAMPLE=builder: a sketch drawn through the topology builder
/// (`SketchEdit.path`): a plate outline by lines and tangent arcs (its
/// top corners), its width the parameter `w`, which names a fastener
/// sheet's cell (`Mine.M3.Clearance_loose * 12`, a formula cell), its side 30;
/// the sheet "Mine" with formulas (GRAVEN_SHEET: opened beside).
pub fn loadBuilderSample() void {
    // ISO metric coarse sizes from the fasteners extension's file, as
    // the sheet "Mine".
    const mine = sheet_view.importFromExtension("fasteners", "sheets/iso-metric-coarse.csv", "Mine") orelse return;
    // Sheet formulas (recomputed as the cells they read change):
    // a cell, a range, and an error.
    const m = &doc.state.model;
    const formulas = [_][3][]const u8{
        .{ "M3", "Clearance loose", "=M3.Clearance_normal + 0.4" },
        .{ "M4", "Tap drill", "=M4.Diameter - M4.Pitch" },
        .{ "M2", "Nut across flats", "=SUM(M1_6.Pitch:M2_5.Pitch) * 4" },
        .{ "M5", "Nut across flats", "=M5.Pitch / 0" },
    };
    // All of it one block through the sheets' controller: one commit,
    // one recalculation, one undo step.
    var sb: layout.sheet.block.Block = .init(doc.state.gpa);
    defer sb.deinit();
    for (formulas) |f| if (m.sheetRowNamed(mine, f[0])) |r| if (m.sheetColumnNamed(mine, f[1])) |c| {
        sb.setCell(r, c, f[2]) catch {};
        // The sheet's style (`sheet/style.zig`): formulas in bold.
        sb.setStyle(.cell(r, c), "weight", "bold") catch {};
    };
    // Merged cells: M20 and M24's clearances as one cell.
    if (m.sheetRowNamed(mine, "M20")) |r| if (m.sheetColumnNamed(mine, "Clearance close")) |c| {
        sb.add(.{ .merge = .{ .row = @intCast(r), .col = @intCast(c), .rows = 2, .cols = 3 } }) catch {};
        sb.setStyle(.{ .row = @intCast(r), .col = @intCast(c), .rows = 2, .cols = 3 }, "fill", "#dfe9f5") catch {};
        sb.setStyle(.{ .row = @intCast(r), .col = @intCast(c), .rows = 2, .cols = 3 }, "align", "centre") catch {};
    };
    // A column shaded, its values to two places; a property Graven does
    // not read, kept.
    if (m.sheetColumnNamed(mine, "Tap drill")) |c| {
        sb.setStyle(.{ .col = @intCast(c), .cols = 1 }, "fill", "lightyellow") catch {};
        sb.setStyle(.{ .col = @intCast(c), .cols = 1 }, "format", "number") catch {};
        sb.setStyle(.{ .col = @intCast(c), .cols = 1 }, "format.thousands", "no") catch {};
    }
    if (m.sheetRowNamed(mine, "M5")) |r| sb.setStyle(.{ .row = @intCast(r), .rows = 1 }, "ink", "firebrick") catch {};
    sb.setStyle(.sheet, "x-sample.note", "kept, not read") catch {};
    _ = app.act(.applySheetBlock, .{ mine, sb.edits.items }) catch {};
    if (platform.env("GRAVEN_SHEET") != null) {
        doc.open_texts_sheet = mine;
        app.env_sheet_opened = true;
    }
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    _ = sketch_session.skEdit(.{ .param = .{ .name = "w", .expr = "Mine.M3.Clearance_loose * 12" } });
    const topo = layout.model.topo_;
    var b: topo.Builder = .init(std.heap.page_allocator, 0);
    defer b.deinit();
    const w: topo.builder.ExprId = @fromBackingInt(@intCast(0));
    const h: topo.builder.ExprId = @fromBackingInt(@intCast(1));
    _ = b.moveTo(.at(0, 0)).lineTo(.{ .x = .ref(w), .y = .of(0) });
    const bottom = b.last();
    _ = b.lineTo(.{ .x = .ref(w), .y = .ref(h) });
    const right = b.last();
    const wl: topo.builder.ExprId = @fromBackingInt(@intCast(2));
    _ = b.tangentArcTo(.{ .x = .ref(wl), .y = .of(40) });
    _ = b.lineTo(.at(10, 40));
    _ = b.tangentArcTo(.at(0, 30));
    _ = b.close();
    _ = b.constrain(.{ .horizontal = bottom }).constrain(.{ .vertical = right });
    _ = b.constrain(.{ .length = .{ .edge = bottom, .value = .ref(w) } });
    _ = b.constrain(.{ .length = .{ .edge = right, .value = .ref(h) } });
    const path = b.path() catch return;
    _ = sketch_session.skEdit(.{ .path = .{ .path = path, .exprs = &.{ "w", "30", "w - 10" } } });
}

pub fn loadSlotsSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const a = sketch_session.skEdit(.{ .slot = .{ .c0 = .{ .x = -40, .y = 12 }, .c1 = .{ .x = -10, .y = 12 }, .r = 6 } }) orelse return;
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = a + skl.library.Slot.side } } } });
    _ = sketch_session.skEdit(.{ .slot = .{ .c0 = .{ .x = -40, .y = -22 }, .c1 = .{ .x = -18, .y = -8 }, .r = 3.5 } });
    _ = sketch_session.skEdit(.{ .arc_slot = .{ .ends = .round, .c = .{ .x = 22, .y = -10 }, .r = 22, .t0 = std.math.degreesToRadians(30), .t1 = std.math.degreesToRadians(150), .w = 7 } });
    _ = sketch_session.skEdit(.{ .arc_slot = .{ .ends = .flat, .c = .{ .x = 22, .y = -10 }, .r = 12, .t0 = std.math.degreesToRadians(200), .t1 = std.math.degreesToRadians(340), .w = 5 } });
    const it = sketch_session.skItem() orelse return;
    const oa = skl.composite.objectOf(it.sketch, a) orelse return;
    sketch_select.skSelectObject(it.sketch, oa, false, null);
}

pub fn loadFilletsSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    // A plate, 40 x 25, its corners joined, its sides level and upright,
    // its bottom left on the origin, its width and height dimensioned.
    const pts = [_]geom.Point{ .{ .x = 0, .y = 0 }, .{ .x = 40, .y = 0 }, .{ .x = 40, .y = 25 }, .{ .x = 0, .y = 25 } };
    var e: [4]u32 = undefined;
    for (0..4) |i| e[i] = sketch_session.skEdit(.{ .segment = .{ .a = pts[i], .b = pts[(i + 1) % 4] } }) orelse return;
    for (0..4) |i| _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = e[i], .role = .end }, .{ .geom = e[(i + 1) % 4], .role = .start } } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = e[0], .role = .start }, .{ .geom = skl.origin } } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = e[0] } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = e[2] } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .vertical = .{ .geom = e[1] } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .vertical = .{ .geom = e[3] } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .distance = .{ .a = .{ .geom = e[0], .role = .start }, .b = .{ .geom = e[0], .role = .end }, .value = 40 } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .distance = .{ .a = .{ .geom = e[1], .role = .start }, .b = .{ .geom = e[1], .role = .end }, .value = 25 } } } });
    // The top right rounded, 6; the bottom right cut, 4.
    const f = sketch_session.skEdit(.{ .fillet = .{ .kind = .fillet, .a = e[1], .keep_a = pts[1], .b = e[2], .keep_b = pts[3], .size = 6 } }) orelse return;
    _ = sketch_session.skEdit(.{ .fillet = .{ .kind = .chamfer, .a = e[0], .keep_a = pts[0], .b = e[1], .keep_b = pts[2], .size = 4 } });
    // A rectangle (a library object), its top right corner rounded, 3.
    const r = sketch_session.skEdit(.{ .rect = .{ .variant = .corners, .b = .{ .x0 = 55, .y0 = 0, .x1 = 80, .y1 = 18 } } }) orelse return;
    if (sketch_session.skItem()) |it| if (skl.composite.objectOf(it.sketch, r)) |ro| {
        if (it.sketch.groups.get(ro)) |g| {
            // Its two edges at (80, 18).
            var at: [2]u32 = undefined;
            var n: usize = 0;
            for (g.geometry.items) |gi| {
                const q0 = it.sketch.point(.{ .geom = gi, .role = .start }) catch continue;
                const q1 = it.sketch.point(.{ .geom = gi, .role = .end }) catch continue;
                const hit = (@abs(q0.x - 80) < 1e-6 and @abs(q0.y - 18) < 1e-6) or (@abs(q1.x - 80) < 1e-6 and @abs(q1.y - 18) < 1e-6);
                if (hit and n < 2) {
                    at[n] = gi;
                    n += 1;
                }
            }
            if (n == 2) _ = sketch_session.skEdit(.{ .fillet = .{ .kind = .fillet, .a = at[0], .keep_a = .{ .x = 55, .y = 0 }, .b = at[1], .keep_b = .{ .x = 55, .y = 0 }, .size = 3 } });
        } else |_| {}
    };
    const it = sketch_session.skItem() orelse return;
    if (skl.composite.objectOf(it.sketch, f)) |o| sketch_select.skSelectObject(it.sketch, o, false, null);
    // The tool on, its corner (the plate's top left) clicked.
    const want = platform.env("GRAVEN_FILLET_TOOL") orelse return;
    sketch_tools.skChooseTool(if (std.mem.eql(u8, want, "chamfer")) .chamfer else .fillet);
    sketch_run.click(pts[3], .{ .on = .{ .point = .{ .geom = e[2], .role = .end } } });
}

/// GRAVEN_SAMPLE=sketch-text: a plate sketched with stroke font text held
/// to it, two of them inked and one a note, and a panel cut from it: the
/// panel shows the inked ones only.
pub fn loadSketchTextSample() void {
    const canvas = doc.shown_space;
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    const index = (doc.sketch_edit orelse return).sketch;
    const P = geom.Point;
    const R = layout.model.sketch_.PointRef;
    _ = sketch_session.skEdit(.{ .rect = .{ .variant = .corners, .b = .{ .x0 = -40, .y0 = -20, .x1 = 40, .y1 = 20 } } }) orelse return;
    const hole = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 25, .y = 0 }, .r = 8 } }) orelse return;
    sketch_session.leaveSketch();
    const sk = &doc.state.model.sketches.items[index].sketch;
    for (sk.geometry.items, 0..) |g, gi| {
        if (g.removed or g.reference or g.construction or g.kind != .segment) continue;
        _ = app.act(.setInk, .{ index, @as(u32, @intCast(gi)), true }) catch {};
    }
    _ = app.act(.setInk, .{ index, hole, true }) catch {};
    const home = app.act(.homeSpace, .{index}) catch return;
    const view = doc.state.model.spaces.items[home].sketch_views.items[0].id;
    const texts = [_]struct { at: P, on: ?R, width: f64, text: []const u8, ink: bool }{
        .{ .at = .{ .x = -35, .y = 8 }, .on = null, .width = 45, .text = "Hershey Simplex: text of strokes, wrapped in its own rows", .ink = true },
        .{ .at = .{ .x = 25, .y = 0 }, .on = .{ .geom = hole, .role = .centre }, .width = 12, .text = "\u{2300}16", .ink = true },
        .{ .at = .{ .x = -35, .y = -27 }, .on = null, .width = 70, .text = "Note: deburr all edges", .ink = false },
    };
    for (texts) |t| {
        const c = app.act(.addSketchText, .{ view, t.at, t.on, t.width }) catch return;
        const r = doc.state.model.regionsIn(c.parent)[c.region];
        const style = layout.model.refId(r.style);
        _ = app.act(.insertText, .{ c.parent, c.region, .{ .index = 0 }, t.text, style }) catch return;
        if (t.ink) app.act(.setTextInk, .{ r.id, true, layout.model.ObjectId.none }) catch return;
    }
    sketch_session.skAccept(index);
    _ = app.act(.insertSketchPanel, .{ canvas, index, P{ .x = 0, .y = 0 } }) catch return;
    // GRAVEN_SAVE=file.gnf: the sample written there.
    if (platform.env("GRAVEN_SAVE")) |path| _ = app.writeDocument(path);
}

pub fn loadTrimSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const P = geom.Point;
    const seg = struct {
        fn f(a: P, b: P) ?u32 {
            return sketch_session.skEdit(.{ .segment = .{ .a = a, .b = b } });
        }
    }.f;
    _ = sketch_session.skEdit(.{ .rect = .{ .variant = .corners, .b = .{ .x0 = -60, .y0 = 10, .x1 = -20, .y1 = 35 } } });
    _ = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = -20, .y = 35 }, .r = 10, .object = true } });
    const l = seg(.{ .x = 10, .y = 20 }, .{ .x = 60, .y = 20 }) orelse return;
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .horizontal = .{ .geom = l } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .distance = .{ .a = .{ .geom = l, .role = .start }, .b = .{ .geom = l, .role = .end }, .value = 50 } } } });
    _ = seg(.{ .x = 25, .y = 8 }, .{ .x = 30, .y = 32 });
    _ = seg(.{ .x = 48, .y = 8 }, .{ .x = 45, .y = 32 });
    // Short of what is ahead.
    _ = seg(.{ .x = -60, .y = -20 }, .{ .x = -40, .y = -16 });
    _ = seg(.{ .x = -20, .y = -30 }, .{ .x = -20, .y = -5 });
    _ = sketch_session.skEdit(.{ .arc = .{ .c = .{ .x = 30, .y = -25 }, .a = .{ .x = 45, .y = -25 }, .b = .{ .x = 30, .y = -10 }, .object = true } });
    _ = seg(.{ .x = 5, .y = -25 }, .{ .x = 25, .y = -25 });
    doc.sk_sel.clearRetainingCapacity();
    sketch_tools.skChooseTool(.trim);
}

pub fn loadArcsSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const lib = skl.library;
    const a = sketch_session.skEdit(.{ .arc = .{ .c = .{ .x = -35, .y = 0 }, .a = .{ .x = -20, .y = 0 }, .b = .{ .x = -35, .y = 15 }, .object = true } }) orelse return;
    const it = sketch_session.skItem() orelse return;
    const oa = skl.composite.objectOf(it.sketch, a) orelse return;
    if ((it.sketch.groups.get(oa) catch return).paramNamed("end")) |p| _ = sketch_session.skEdit(.{ .param_apply = .{ .object = oa, .param = p.id, .value = std.math.degreesToRadians(200) } });
    if (tools.circleThrough(.{ .x = -5, .y = -5 }, .{ .x = 15, .y = -5 }, .{ .x = 5, .y = 8 })) |c| {
        _ = sketch_session.skEdit(.{ .arc = .{ .c = c, .a = .{ .x = 15, .y = -5 }, .b = .{ .x = -5, .y = -5 }, .by = .three_points, .through = .{ .x = 5, .y = 8 }, .object = true } });
    }
    const line = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = 25, .y = -10 }, .b = .{ .x = 45, .y = -10 } } }) orelse return;
    if (lib.tangentArc(.{ .x = 45, .y = -10 }, .{ .x = 1, .y = 0 }, .{ .x = 55, .y = 5 })) |ta| if (sketch_session.skEdit(.{ .arc = .{ .c = ta.c, .a = ta.a, .b = ta.b, .by = .tangent, .object = true } })) |g| {
        const at: skl.PointRef = .{ .geom = g, .role = if (ta.from_p) .start else .end };
        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ at, .{ .geom = line, .role = .end } } } } });
        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .normal = .{ .from = .{ .geom = g, .role = .centre }, .to = at, .line = line } } } });
    };
    if (sketch_session.skItem()) |now| sketch_select.skSelectObject(now.sketch, oa, false, null);
}

/// Circles as library objects: about a centre (its radius applied to
/// 12, chosen), on a diameter, tangent to a line and tangent to a circle.
pub fn loadCirclesSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const lib = skl.library;
    const a = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = -40, .y = 0 }, .r = 8, .object = true } }) orelse return;
    const it = sketch_session.skItem() orelse return;
    const oa = skl.composite.objectOf(it.sketch, a) orelse return;
    if ((it.sketch.groups.get(oa) catch return).paramNamed("r")) |p| _ = sketch_session.skEdit(.{ .param_apply = .{ .object = oa, .param = p.id, .value = 12 } });
    _ = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = -10, .y = 0 }, .r = 8, .object = true } });
    const line = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = 5, .y = -12 }, .b = .{ .x = 40, .y = -12 } } }) orelse return;
    if (lib.tangentCircle(.{ .x = 20, .y = -12 }, .{ .x = 0, .y = 1 }, .{ .x = 26, .y = 2 })) |tc| if (sketch_session.skEdit(.{ .circle = .{ .c = tc.c, .r = tc.r, .object = true } })) |g| {
        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = line, .b = g } } } });
    };
    const big = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 50, .y = 0 }, .r = 7, .object = true } }) orelse return;
    if (lib.tangentCircle(.{ .x = 57, .y = 0 }, .{ .x = 1, .y = 0 }, .{ .x = 61, .y = 6 })) |tc| if (sketch_session.skEdit(.{ .circle = .{ .c = tc.c, .r = tc.r, .object = true } })) |g| {
        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = big, .b = g } } } });
    };
    if (sketch_session.skItem()) |now| sketch_select.skSelectObject(now.sketch, oa, false, null);
}

/// GRAVEN_SAMPLE=sketch-transforms: objects in a sketch with transforms
/// over their geometry as made: a circle (r 10) skewed 30° and squashed to
/// 70 %, an exact ellipse now, a line outside it held tangent (evaluated
/// in the circle's own frame, where tangency is the same); a rectangle
/// (30 × 20) turned 30°, a line's end held to its corner (after the turn).
/// The circle is chosen: its parameter still says r 10.
pub fn loadSketchTransformsSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const c = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = -30, .y = 0 }, .r = 10, .object = true } }) orelse return;
    var it = sketch_session.skItem() orelse return;
    const oc = skl.composite.objectOf(it.sketch, c) orelse return;
    _ = sketch_session.skEdit(.{ .object_transform = .{ .object = oc, .xf = .{ .skew_x = std.math.degreesToRadians(30), .scale_y = 0.7 } } });
    const line = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = -55, .y = -14 }, .b = .{ .x = -5, .y = -12 } } }) orelse return;
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .tangent = .{ .a = line, .b = c } } } });
    // r as made, applied again: the tangent line follows.
    it = sketch_session.skItem() orelse return;
    if ((it.sketch.groups.get(oc) catch return).paramNamed("r")) |p| _ = sketch_session.skEdit(.{ .param_apply = .{ .object = oc, .param = p.id, .value = 10 } });
    const rg = sketch_session.skEdit(.{ .rect = .{ .variant = .corners, .b = .{ .x0 = 10, .y0 = -10, .x1 = 40, .y1 = 10 } } }) orelse return;
    it = sketch_session.skItem() orelse return;
    const orr = skl.composite.objectOf(it.sketch, rg) orelse return;
    // Free to turn: its side held level let go.
    it = sketch_session.skItem() orelse return;
    {
        const bottom = (it.sketch.groups.get(orr) catch return).geometry.items[skl.library.Rect.bottom];
        var k = it.sketch.constraints.items.len;
        while (k > 0) {
            k -= 1;
            const ck = it.sketch.constraints.items[k].kind;
            if (ck == .parallel and (ck.parallel.a == bottom or ck.parallel.b == bottom)) {
                _ = sketch_session.skEdit(.{ .unconstrain = @intCast(k) });
                break;
            }
        }
    }
    _ = sketch_session.skEdit(.{ .object_transform = .{ .object = orr, .xf = .{ .rotate = std.math.degreesToRadians(30) } } });
    it = sketch_session.skItem() orelse return;
    const top = (it.sketch.groups.get(orr) catch return).geometry.items[skl.library.Rect.top];
    const lead = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = 60, .y = 25 }, .b = .{ .x = 45, .y = 15 } } }) orelse return;
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = lead, .role = .end }, .{ .geom = top, .role = .start } } } } });
    if (sketch_session.skItem()) |now| sketch_select.skSelectObject(now.sketch, oc, false, null);
}

/// Ellipses as library objects: one turned 20° (chosen), and an
/// elliptical arc beside it.
pub fn loadEllipsesSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const a = sketch_session.skEdit(.{ .ellipse = .{ .c = .{ .x = -25, .y = 0 }, .major = .{ .x = -8, .y = 0 }, .b = 9 } }) orelse return;
    const it = sketch_session.skItem() orelse return;
    const oa = skl.composite.objectOf(it.sketch, a) orelse return;
    if ((it.sketch.groups.get(oa) catch return).paramNamed("angle")) |p| _ = sketch_session.skEdit(.{ .param_apply = .{ .object = oa, .param = p.id, .value = std.math.degreesToRadians(20) } });
    _ = sketch_session.skEdit(.{ .ellipse = .{ .c = .{ .x = 25, .y = 0 }, .major = .{ .x = 40, .y = 0 }, .b = 8, .ends = .{ -0.3, 3.6 } } });
    if (sketch_session.skItem()) |now| sketch_select.skSelectObject(now.sketch, oa, false, null);
}

/// GRAVEN_SAMPLE=bezier: Bézier curves in a new sketch: an S-curve
/// (chosen, its handles shown) with a segment across it, and an arch
/// closed by a segment, its area filled. GRAVEN_BEZIER_PULL=x,y: the
/// S-curve's middle then pulled to there.
pub fn loadBezierSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const s_curve = sketch_session.skEdit(.{ .bezier = .{ .p = .{ .{ .x = -40, .y = -10 }, .{ .x = -30, .y = 25 }, .{ .x = -10, .y = -25 }, .{ .x = 0, .y = 10 } } } }) orelse return;
    _ = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = -45, .y = 0 }, .b = .{ .x = 5, .y = 0 } } });
    const arch = sketch_session.skEdit(.{ .bezier = .{ .p = .{ .{ .x = 15, .y = -10 }, .{ .x = 15, .y = 20 }, .{ .x = 45, .y = 20 }, .{ .x = 45, .y = -10 } } } }) orelse return;
    const base = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = 15, .y = -10 }, .b = .{ .x = 45, .y = -10 } } }) orelse return;
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = arch, .role = .start }, .{ .geom = base, .role = .start } } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = arch, .role = .end }, .{ .geom = base, .role = .end } } } } });
    const r = doc.sketch_edit.?;
    for ([_]u32{ s_curve, arch, base }) |g| _ = app.act(.setInk, .{ r.sketch, g, true }) catch {};
    if (app.act(.addFillStyle, .{"Blue", layout.model.FillStyle{ .color = .hex("#3a7fc0"), .pattern = .solid }})) |id| {
        _ = app.act(.setCurrentFill, .{id}) catch {};
        _ = app.act(.setFill, .{ r.sketch, @as([]const u32, &.{ arch, base }), true, true }) catch {};
    } else |_| {}
    if (platform.env("GRAVEN_BEZIER_PULL")) |v| {
        var parts = std.mem.splitScalar(u8, v, ',');
        const x = std.fmt.parseFloat(f64, parts.first()) catch 0;
        const y = std.fmt.parseFloat(f64, parts.next() orelse "0") catch 0;
        _ = sketch_session.skEdit(.{ .bezier_pull = .{ .g = s_curve, .t = 0.5, .to = .{ .x = x, .y = y } } });
    }
    sketch_select.skClickSelect(.{ .curve = s_curve }, false);
    doc.state.view.cx = 2;
    doc.state.view.cy = 0;
    doc.state.view.ppm = 12;
    doc.state.view.fit = null;
}

/// Every sigil (Mnemopyx 2026-12-23): each kind of constraint that has
/// one, some sharing a point of contact (a row), and one moved.
pub fn loadSigilsSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const add = struct {
        fn seg(x0: f64, y0: f64, x1: f64, y1: f64) u32 {
            return sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = x0, .y = y0 }, .b = .{ .x = x1, .y = y1 } } }) orelse 0;
        }
        fn hold(kind: @FieldType(layout.model.sketch_.Constraint, "kind")) u32 {
            return sketch_session.skEdit(.{ .constrain = .{ .kind = kind } }) orelse 0;
        }
    };
    // Three at one middle: level, parallel, equal.
    const top = add.seg(-60, 32, -25, 32);
    const under = add.seg(-60, 18, -25, 18);
    _ = add.hold(.{ .equal = .{ .a = top, .b = under } });
    _ = add.hold(.{ .parallel = .{ .a = top, .b = under } });
    _ = add.hold(.{ .horizontal = .{ .geom = under } });
    // Dimensioned: the row and the set's note keep clear of its value.
    _ = add.hold(.{ .distance = .{ .a = .{ .geom = under, .role = .start }, .b = .{ .geom = under, .role = .end }, .value = 35 } });
    // Square to the first, its sigil moved.
    const post = add.seg(-10, 34, -10, 14);
    const square = add.hold(.{ .perpendicular = .{ .a = top, .b = post } });
    _ = sketch_session.skEdit(.{ .place = .{ .c = square, .place = .{ .sigil = .{ .x = 5, .y = 6 } } } });
    // A line touching a circle; a point held on the circle and pinned.
    const round = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 18, .y = 25 }, .r = 8 } }) orelse return;
    const touching = add.seg(5, 17, 32, 17);
    _ = add.hold(.{ .tangent = .{ .a = touching, .b = round } });
    const spoke = add.seg(26, 25, 40, 30);
    _ = add.hold(.{ .fixed = .{ .p = .{ .geom = spoke, .role = .start }, .at = .{ .x = 26, .y = 25 } } });
    _ = add.hold(.{ .point_on = .{ .p = .{ .geom = spoke, .role = .start }, .on = round } });
    // Two ends mirrored about an axis.
    const axis = add.seg(56, 35, 56, 14);
    const left = add.seg(48, 28, 50, 16);
    const right = add.seg(64, 28, 62, 16);
    _ = add.hold(.{ .symmetric = .{ .p = .{ .geom = left, .role = .start }, .q = .{ .geom = right, .role = .start }, .line = axis } });
    // Two equal angles.
    const a0 = add.seg(-60, -25, -35, -25);
    const a1 = add.seg(-60, -25, -40, -8);
    const b0 = add.seg(-25, -25, 0, -25);
    const b1 = add.seg(-25, -25, -5, -8);
    _ = add.hold(.{ .equal_angle = .{ .a = a0, .b = a1, .c = b0, .d = b1 } });
    // Two equal distances, a direction, and a radius square to a line.
    const d0 = add.seg(15, -8, 15, -14);
    const d1 = add.seg(30, -8, 30, -14);
    _ = add.hold(.{ .equal_distance = .{
        .a = .{ .points = .{ .{ .geom = d0, .role = .start }, .{ .geom = d0, .role = .end } } },
        .b = .{ .points = .{ .{ .geom = d0, .role = .end }, .{ .geom = d1, .role = .end } } },
    } });
    const slope = add.seg(12, -28, 32, -22);
    _ = add.hold(.{ .direction = .{ .a = .{ .geom = slope, .role = .start }, .b = .{ .geom = slope, .role = .end }, .value = 0.3 } });
    const side = add.seg(48, -10, 70, -10);
    const radius = add.seg(58, -25, 58, -10);
    _ = add.hold(.{ .normal = .{ .from = .{ .geom = radius, .role = .start }, .to = .{ .geom = radius, .role = .end }, .line = side } });
    doc.sk_dim = null;
    doc.sk_sel.clearRetainingCapacity();
    doc.state.view.cx = 4;
    doc.state.view.cy = 3;
    doc.state.view.ppm = 15;
    doc.state.view.fit = null;
}

/// Divided paths (the owner, 2026-11-30): a Bézier S-curve in 12 parts
/// (every third mark longer), a circle in 24 (every sixth), and a path
/// of a segment, a quarter arc and a segment in 8; the S-curve's marks
/// chosen.
pub fn loadWiresSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    const s_curve = sketch_session.skEdit(.{ .bezier = .{ .p = .{ .{ .x = -60, .y = -10 }, .{ .x = -50, .y = 25 }, .{ .x = -30, .y = -25 }, .{ .x = -20, .y = 10 } } } }) orelse return;
    const circle = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 10, .y = 0 }, .r = 15 } }) orelse return;
    // Down, round a quarter (counter-clockwise from its left to its
    // bottom), then across.
    const s1 = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = 35, .y = 15 }, .b = .{ .x = 35, .y = -5 } } }) orelse return;
    const arc = sketch_session.skEdit(.{ .arc = .{ .c = .{ .x = 45, .y = -5 }, .a = .{ .x = 35, .y = -5 }, .b = .{ .x = 45, .y = -15 } } }) orelse return;
    const s2 = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = 45, .y = -15 }, .b = .{ .x = 65, .y = -15 } } }) orelse return;
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = s1, .role = .end }, .{ .geom = arc, .role = .start } } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = arc, .role = .end }, .{ .geom = s2, .role = .start } } } } });
    const w_s = sketch_session.skEdit(.{ .wire = .{ .found = &.{.{ .geom = s_curve }}, .count = 12 } }) orelse return;
    _ = sketch_session.skEdit(.{ .wire_count = .{ .w = w_s, .count = 12, .major = 3 } });
    const w_c = sketch_session.skEdit(.{ .wire = .{ .found = &.{.{ .geom = circle }}, .count = 24 } }) orelse return;
    _ = sketch_session.skEdit(.{ .wire_count = .{ .w = w_c, .count = 24, .major = 6 } });
    _ = sketch_session.skEdit(.{ .wire = .{ .found = &.{ .{ .geom = s1 }, .{ .geom = arc }, .{ .geom = s2 } }, .count = 8 } });
    doc.sk_sel.clearRetainingCapacity();
    doc.sk_sel.append(doc.state.gpa, .{ .wire = w_s }) catch {};
    doc.state.view.cx = 2;
    doc.state.view.cy = 0;
    doc.state.view.ppm = 12;
    doc.state.view.fit = null;
}

pub fn loadTessellationSample() void {
    sketch_session.newSketchInOwnSpace();
    sketch_session.followHome();
    if (doc.sketch_edit == null) return;
    _ = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = -62, .y = -15 }, .b = .{ .x = -42, .y = -15 } } });
    _ = sketch_session.skEdit(.{ .arc = .{ .c = .{ .x = -42, .y = 0 }, .a = .{ .x = -42, .y = -15 }, .b = .{ .x = -42, .y = 15 } } });
    _ = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = -42, .y = 15 }, .b = .{ .x = -62, .y = 15 } } });
    _ = sketch_session.skEdit(.{ .segment = .{ .a = .{ .x = -62, .y = 15 }, .b = .{ .x = -62, .y = -15 } } });
    const square = [_]geom.Point{ .{ .x = -15, .y = -15 }, .{ .x = 15, .y = -15 }, .{ .x = 15, .y = 15 }, .{ .x = -15, .y = 15 } };
    for (square, 0..) |p, i| _ = sketch_session.skEdit(.{ .segment = .{ .a = p, .b = square[(i + 1) % 4] } });
    _ = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 40, .y = 0 }, .r = 15 } });
    const Made = struct {
        fn obj(g: ?u32) ?skl.GroupId {
            const it = sketch_session.skItem() orelse return null;
            return skl.composite.objectOf(it.sketch, g orelse return null);
        }
        fn set(o: ?skl.GroupId, name: []const u8, v: f64) void {
            _ = sketch_session.skEdit(.{ .object_prop = .{ .object = o orelse return, .name = name, .value = v } });
        }
    };
    _ = sketch_session.skEdit(.{ .tessellate = .{ .at = .{ .x = -50, .y = 0 }, .sides = 6, .spacing = 6 } });
    const s = Made.obj(sketch_session.skEdit(.{ .tessellate = .{ .at = .{ .x = 0, .y = 0 }, .sides = 4, .spacing = 7, .whole = true } }));
    Made.set(s, "angle", 15 * std.math.pi / 180.0);
    Made.set(s, "margin", 2);
    const t = Made.obj(sketch_session.skEdit(.{ .tessellate = .{ .at = .{ .x = 40, .y = 0 }, .sides = 3, .spacing = 5 } }));
    Made.set(t, "margin", 1.5);
    if (t) |o| if (sketch_session.skItem()) |it| sketch_select.skSelectObject(it.sketch, o, false, null);
}

/// GRAVEN_WORK_AREA: a frame "Work area" bounded by `v` (x0,y0,x1,y1 mm)
/// holding the canvas's panels, shown.
pub fn sampleWorkArea(v: []const u8) void {
    var it = std.mem.splitScalar(u8, v, ',');
    var c: [4]f64 = undefined;
    for (&c) |*x| x.* = std.fmt.parseFloat(f64, it.next() orelse return) catch return;
    const f = app.act(.addFrame, .{ @as([]const u8, "Work area"), @as(?geom.Box, .{ .x0 = c[0], .y0 = c[1], .x1 = c[2], .y1 = c[3] }) }) catch return;
    var ids: std.ArrayList(ObjectId) = .empty;
    const cv = doc.state.model.canvasIndex() orelse return;
    for (doc.state.model.panels.items) |pn| if (layout.model.refId(pn.space) == app.spaceId(cv)) ids.append(doc.state.gpa, pn.id) catch {};
    if (ids.items.len > 0) _ = app.act(.moveToSpace, .{ @as([]const ObjectId, ids.items), f }) catch {};
    doc.shown_space = f;
    doc.state.context = .{ .space = f };
    doc.state.view.fit = .{ .x0 = c[0] - 20, .y0 = c[1] - 20, .x1 = c[2] + 20, .y1 = c[3] + 20 };
}

/// GRAVEN_SAMPLE=sketch: the ready-made rectangle sketch edited on the
/// canvas, its width dimension moved below it (extension lines) and its
/// value along, its height's to the right: dimensions after drafting
/// practice, to look at.
/// Three text columns in a panel, kept by constraints to two construction
/// lines on the canvas (`GRAVEN_SAMPLE=columns`): the first column's top
/// 12 mm below the horizontal line and its left 8 mm right of the
/// vertical one (ends in different frames), its width 55 mm, gutters of
/// 6 mm, the others as wide as it and level with it.
pub fn loadColumnsSample() !void {
    return loadColumnsSampleWith(true);
}

pub fn loadColumnsSampleWith(constrained: bool) !void {
    const m = &doc.state.model;
    const space = doc.shown_space;
    const style = try app.labelStyle();
    const p = try m.placePanel("Panel", .{ .space = layout.space_list.refTo(layout.model.Space, m.spaces.items[space]), .w = layout.model.measure.mm(210), .h = layout.model.measure.mm(150) }, .{ .x = 30, .y = 20 });
    var ids: [3]layout.model.ObjectId = undefined;
    for ([_]f64{ 15, 80, 150 }, [_]f64{ 48, 60, 44 }, [_]f64{ 125, 118, 121 }, 0..) |x, w, top, k| {
        var nb: [16]u8 = undefined;
        const r = try m.addTracks(.{ .panel = p }, .{ .name = try std.fmt.bufPrint(&nb, "Column{d}", .{k + 1}), .origin = .{ .x = x, .y = top }, .style = style, .count = 16, .length = w / 6, .pitch = 6 });
        ids[k] = m.panels.items[p].content.regions.items[r].id;
    }
    const hi = try m.addGuide(space, .{ .x = 0, .y = 175 }, 0);
    m.spaces.items[space].guides.items[hi].lock = .horizontal;
    const hid = m.spaces.items[space].guides.items[hi].id;
    const vi = try m.addGuide(space, .{ .x = 40, .y = 0 }, 90);
    m.spaces.items[space].guides.items[vi].lock = .vertical;
    const vid = m.spaces.items[space].guides.items[vi].id;
    try doc.hist.snapshot(m);
    doc.state.view.fit = .{ .x0 = 25, .y0 = 15, .x1 = 245, .y1 = 185 };
    if (!constrained) return;
    const C = layout.model.Constraint;
    const list = [_]C{
        .{ .a = .{ .object = .by(ids[0]), .feature = .top }, .b = .{ .object = .by(hid), .feature = .origin_y }, .value = 12, .side = -1 },
        .{ .a = .{ .object = .by(ids[0]), .feature = .left }, .b = .{ .object = .by(vid), .feature = .origin_x }, .value = 8 },
        .{ .a = .{ .object = .by(ids[0]), .feature = .right }, .b = .{ .object = .by(ids[0]), .feature = .left }, .value = 55 },
        .{ .a = .{ .object = .by(ids[1]), .feature = .left }, .b = .{ .object = .by(ids[0]), .feature = .right }, .value = 6 },
        .{ .a = .{ .object = .by(ids[2]), .feature = .left }, .b = .{ .object = .by(ids[1]), .feature = .right }, .value = 6 },
        .{ .kind = .equal_size, .a = .{ .object = .by(ids[1]), .feature = .left }, .b = .{ .object = .by(ids[0]), .feature = .left } },
        // Joins the first: one set of the three (`addConstraint`).
        .{ .kind = .equal_size, .a = .{ .object = .by(ids[2]), .feature = .left }, .b = .{ .object = .by(ids[0]), .feature = .left } },
        .{ .a = .{ .object = .by(ids[1]), .feature = .top }, .b = .{ .object = .by(ids[0]), .feature = .top } },
        .{ .a = .{ .object = .by(ids[2]), .feature = .top }, .b = .{ .object = .by(ids[0]), .feature = .top } },
    };
    for (list, 0..) |c, k| {
        const id = try app.act(.addConstraint, .{c});
        // The dimensions off the columns: above them, or left of them.
        const across: f64 = switch (k) {
            0 => 33,
            1, 2, 3, 4 => -57,
            else => 0,
        };
        if (across != 0) _ = app.act(.setConstraintPlace, .{ id, layout.model.ConstraintPlace{ .offset = across } }) catch {};
    }
    doc.state.view.fit = .{ .x0 = 25, .y0 = 15, .x1 = 245, .y1 = 185 };
}

/// GRAVEN_SAMPLE=shapes (the owner, 2026-12-02: shaped containers): a
/// circle on the canvas whose text fits inside it; an ellipse the canvas's
/// own text flows round; a round-rect promoted to a panel, a hexagon drawn
/// on it that the panel's text flows round.
pub fn loadShapesSample() !void {
    const m = &doc.state.model;
    const space = doc.shown_space;
    const style = try app.labelStyle();
    const words = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. How vexingly quick daft zebras jump. Sphinx of black quartz, judge my vow. ";
    var buf: [words.len * 4]u8 = undefined;
    for (0..4) |k| @memcpy(buf[k * words.len ..][0..words.len], words);
    // A circle, its text inside it.
    const circle = try m.addShape(space, .none, .circle, .{ .x0 = 0, .y0 = 0, .x1 = 80, .y1 = 80 }, 0);
    _ = try m.addTracks(.{ .panel = circle }, .{ .name = "Inside", .origin = .{ .x = 0, .y = 80 }, .style = style, .count = 16, .length = 80.0 / 5.0, .pitch = 5 });
    try m.insertRun(.{ .panel = circle }, 0, 0, .{ .style = m.refFor(layout.model.TextStyle, style), .content = buf[0 .. words.len * 2] });
    // An ellipse the canvas's text flows round.
    _ = try m.addShape(space, .none, .ellipse, .{ .x0 = 135, .y0 = 25, .x1 = 175, .y1 = 55 }, 0);
    const r = try m.addTracks(.{ .space = space }, .{ .name = "Around", .origin = .{ .x = 100, .y = 80 }, .style = style, .count = 16, .length = 110.0 / 5.0, .pitch = 5 });
    try m.insertRun(.{ .space = space }, r, 0, .{ .style = m.refFor(layout.model.TextStyle, style), .content = &buf });
    // A round-rect promoted to a panel, a hexagon on it.
    const rr = try m.addShape(space, .none, .round_rect, .{ .x0 = 0, .y0 = -90, .x1 = 210, .y1 = -15 }, 0);
    try m.setShapeParam(rr, "r", 12);
    try m.setPanelPromoted(rr, true);
    try m.setPanelMargins(rr, .all(5));
    const pid = m.panels.items[rr].id;
    _ = try m.addShape(space, pid, .polygon, .{ .x0 = 80, .y0 = -75, .x1 = 130, .y1 = -30 }, 6);
    const po = m.posOf(m.panels.items[rr]);
    _ = try m.addTracks(.{ .panel = rr }, .{ .name = "Text", .origin = .{ .x = 0, .y = -15 - po.y }, .style = style, .count = 16, .length = 210.0 / 5.0, .pitch = 5 });
    try m.insertRun(.{ .panel = rr }, 0, 0, .{ .style = m.refFor(layout.model.TextStyle, style), .content = buf[0 .. words.len * 2] });
    try doc.hist.snapshot(m);
    doc.state.view.fit = .{ .x0 = -10, .y0 = -100, .x1 = 220, .y1 = 90 };
}

/// GRAVEN_SAMPLE=holes: a plate 12 mm thick with holes of each kind as the
/// Hole tool makes them, a pair of each: counterbored and countersunk
/// through, their diameter the M4 clearance of the sheet "Mine", and
/// drilled 7 mm deep.
pub fn loadHolesSample() !void {
    const m = &doc.state.model;
    const mm = layout.model.measure.mm;
    const FabHoles = layout.model.FabHoles;
    const FabLayer = layout.model.FabLayer;
    _ = sheet_view.importFromExtension("fasteners", "sheets/iso-metric-coarse.csv", "Mine");
    const pi = try m.addShape(doc.shown_space, .none, .round_rect, .{ .x0 = 0, .y0 = 0, .x1 = 90, .y1 = 40 }, 0);
    try m.setPanelPromoted(pi, true);
    const ar = dvui.currentWindow().arena();
    var fab = m.panels.items[pi].part.fab;
    fab.thickness = layout.model.lengthMm(12);
    fab.process = m.refFor(layout.model.Process, try m.addProcess(layout.model.process.builtin("Generic FDM, 0.4 mm nozzle").?));
    var layers: std.ArrayList(FabLayer) = .empty;
    try layers.appendSlice(ar, &layout.fab.padLayers(fab));
    const kinds = [_]struct { name: []const u8, x: f64, depth: ?f64, like: FabHoles }{
        .{ .name = "Counterbored", .x = 15, .depth = null, .like = .{ .diameter = mm(4.5), .cut = .counterbore, .cut_diameter = mm(8), .cut_depth = mm(4.5) } },
        .{ .name = "Countersunk", .x = 45, .depth = null, .like = .{ .diameter = mm(4.5), .cut = .countersink, .cut_diameter = mm(9) } },
        .{ .name = "Drilled", .x = 75, .depth = 7, .like = .{ .diameter = mm(5) } },
    };
    for (kinds) |k| {
        const si = try m.addSketchSpace(k.name);
        const sk = m.sketches.items[si];
        try m.setSketchSupport(si, .{ .panel = m.refFor(layout.model.Face, m.panels.items[pi].id) });
        for ([_]f64{ 12, 28 }) |y| _ = try m.editSketch(si, .{ .point = .{ .at = .{ .x = k.x, .y = y } } });
        var like = k.like;
        like.sketch = m.refFor(layout.model.SketchItem, sk.id);
        try layers.append(ar, .{ .name = k.name, .source = .{ .holes = like }, .depth = if (k.depth) |d| mm(d) else null, .on = .{}, .op = .subtract });
    }
    fab.layers = layers.items;
    try m.setPanelFab(pi, fab);
    for (m.sketches.items[m.sketches.items.len - 3 ..][0..2]) |sk| m.typeHoleSize(sk.id, .diameter, "=Mine.M4.Clearance_normal") catch {};
    try doc.hist.snapshot(m);
    doc.state.context = .{ .panel = pi };
    doc.state.view.fit = .{ .x0 = -10, .y0 = -10, .x1 = 100, .y1 = 50 };
    // GRAVEN_SAVE=file.gnf: the sample written there.
    if (platform.env("GRAVEN_SAVE")) |path| _ = app.writeDocument(path);
}

pub fn loadSketchSample() void {
    const index = app.act(.addShapeSketch, .{layout.model.ShapeSketch.rectangle}) catch return;
    // Placed on the canvas as New sketch places one (a view of it there),
    // so it stays there, chosen again, once left.
    const vi = app.act(.addSketchView, .{ doc.shown_space, index, geom.Point{ .x = 0, .y = 0 } }) catch return;
    sketch_session.enterSketch(.{ .space = doc.shown_space, .index = vi });
    const sk = &doc.state.model.sketches.items[index].sketch;
    for (sk.constraints.items, 0..) |c, ci| {
        if (std.mem.eql(u8, c.expr, "w")) _ = sketch_session.skEdit(.{ .place = .{ .c = @intCast(ci), .place = .{ .offset = -12, .text = 3 } } });
        if (std.mem.eql(u8, c.expr, "h")) _ = sketch_session.skEdit(.{ .place = .{ .c = @intCast(ci), .place = .{ .offset = -10 } } });
    }
    doc.state.view.cx = 0;
    doc.state.view.cy = -3;
    doc.state.view.ppm = 40;
    doc.state.view.fit = null;
}

/// GRAVEN_SAMPLE=diameters: the rectangle sketch with circles and an arc
/// beside it, dimensioned across: a driving diameter turned to 30° with
/// its value beyond the circle, a small circle's reference diameter
/// (arrows outside), an arc's diameter, a circle's radius.
pub fn loadDiametersSample() void {
    loadSketchSample();
    const big = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = -12, .y = 0 }, .r = 3 } }) orelse return;
    const small = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 17, .y = 5 }, .r = 0.6 } }) orelse return;
    const arc = sketch_session.skEdit(.{ .arc = .{ .c = .{ .x = 11, .y = -4 }, .a = .{ .x = 13, .y = -4 }, .b = .{ .x = 9, .y = -4 } } }) orelse return;
    const ring = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 0, .y = 9 }, .r = 2 } }) orelse return;
    const d0 = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .diameter = .{ .g = big, .value = 6 } } } }) orelse return;
    _ = sketch_session.skEdit(.{ .place = .{ .c = d0, .place = .{ .angle = std.math.pi / 6.0, .text = 5.5 } } });
    const d1 = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .diameter = .{ .g = small, .value = 1.2 } } } }) orelse return;
    _ = sketch_session.skEdit(.{ .reference = .{ .c = d1, .on = true } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .diameter = .{ .g = arc, .value = 4 } } } });
    _ = sketch_session.skEdit(.{ .constrain = .{ .kind = .{ .radius = .{ .g = ring, .value = 2 } } } });
    doc.state.view.cx = 0;
    doc.state.view.cy = 1;
    doc.state.view.ppm = 28;
}

/// GRAVEN_SAMPLE=sketch-panel: the ready-made rectangle, its edges and a
/// circle inside inked, inserted onto the canvas as a panel (the circle a
/// hole in it).
/// A polar array of eight on the canvas (GRAVEN_SAMPLE=array), chosen.
pub fn loadArraySample() void {
    const gi = app.act(.addArray, .{ Parent{ .space = doc.shown_space }, geom.Point{ .x = 0, .y = 0 }, true, @as(u32, 8), @as(u32, 1), geom.Point{ .x = 20, .y = 90 }, @as(f64, 360) }) catch return;
    doc.state.context = .{ .grid = .{ .parent = .{ .space = doc.shown_space }, .index = gi } };
    doc.state.view.cx = 0;
    doc.state.view.cy = 0;
    doc.state.view.ppm = 12;
    doc.state.view.fit = null;
}

/// GRAVEN_SAMPLE=grid-fill (the owner, 2026-11-29): a hexagonal mesh in a
/// face. A rectangle's face filled with triangles as a grid fill, 2 mm
/// kept clear inside it; made a panel; a regular hexagon cut on every
/// corner of the triangles (1.2 mm webs between them), those at the edge
/// clipped to the fill.
pub fn loadGridFillSample() void {
    const index = app.act(.addSketchFrom, .{ layout.model.ShapeSketch.rectangle, @as([]const u8, "Mesh") }) catch return;
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "w", .expr = "80" } } }) catch {};
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "h", .expr = "50" } } }) catch {};
    {
        const sk = &doc.state.model.sketches.items[index].sketch;
        for (sk.geometry.items, 0..) |g, gi| {
            if (g.removed or g.reference or g.construction) continue;
            if (g.kind == .segment) _ = app.act(.setInk, .{ index, @as(u32, @intCast(gi)), true }) catch {};
        }
    }
    // Triangles with sides of 8 mm (centres 8/√3 apart), a corner at the
    // middle.
    const side = 8.0;
    const g = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .tessellate = .{ .at = .{ .x = 0, .y = 0 }, .sides = 3, .spacing = side / @sqrt(3.0) } } }) catch return;
    const obj = blk: {
        const sk = &doc.state.model.sketches.items[index].sketch;
        break :blk skl.composite.objectOf(sk, g) orelse return;
    };
    const Set = struct {
        fn f(i: usize, o: skl.GroupId, name: []const u8, v: f64) void {
            _ = app.act(.editSketch, .{ i, layout.model.SketchEdit{ .object_prop = .{ .object = o, .name = name, .value = v } } }) catch {};
        }
    };
    Set.f(index, obj, "margin", 2);
    // A corner of the triangles on the face's middle: the tile centred
    // there moved down by its centre's height over its base.
    Set.f(index, obj, "y", side / @sqrt(3.0) / 2.0);
    Set.f(index, obj, "grid", 1);
    const pi = app.act(.insertSketchPanel, .{ doc.shown_space, index, geom.Point{ .x = 0, .y = 0 } }) catch return;
    doc.state.model.syncGridFills() catch {};
    const grids = doc.state.model.gridsIn(.{ .panel = pi });
    const gi = for (grids, 0..) |x, k| {
        if (x.fill) break k;
    } else return;
    const proto = app.act(.addPrototype, .{"Cell", layout.model.PrototypeSpec{}}) catch return;
    const hex = app.act(.addShapeSketch, .{layout.model.ShapeSketch.hexagon}) catch return;
    const w = side - 1.2;
    _ = app.act(.addStamp, .{ layout.model.Parent{ .panel = pi }, gi, layout.model.Stamp{ .name = "Cells", .prototype = doc.state.model.protoRef(proto), .role = .hole, .w = layout.model.measure.mm(w), .h = layout.model.measure.mm(w * 2 / @sqrt(3.0)), .sketch = layout.space_list.refTo(layout.model.SketchItem, doc.state.model.sketches.items[hex]) } }) catch return;
    _ = app.act(.fillGrid, .{ layout.model.Parent{ .panel = pi }, gi, @as(usize, 0) }) catch {};
    doc.state.context = .{ .grid = .{ .parent = .{ .panel = pi }, .index = gi } };
    // GRAVEN_FILL_MARGIN=mm: the fill's margin changed after (corners
    // left outside: their instances flagged).
    if (platform.env("GRAVEN_FILL_MARGIN")) |v| Set.f(index, obj, "margin", std.fmt.parseFloat(f64, v) catch 2);
    // GRAVEN_FILL_ANGLE=degrees: the pattern turned after; the cells turn
    // with it (GRAVEN_STAMP_TURN=0: they keep upright).
    if (platform.env("GRAVEN_FILL_ANGLE")) |v| Set.f(index, obj, "angle", std.math.degreesToRadians(std.fmt.parseFloat(f64, v) catch 0));
    if (platform.env("GRAVEN_STAMP_TURN")) |v| if (std.mem.eql(u8, v, "0")) {
        var st = doc.state.model.gridsIn(.{ .panel = pi })[gi].stamps.items[0].*;
        st.turn = false;
        _ = app.act(.setStamp, .{ layout.model.Parent{ .panel = pi }, gi, @as(usize, 0), st }) catch {};
    };
    // GRAVEN_SKETCH_EDIT=1: its sketch being edited, in its own space (the
    // triangles' corners shown as points).
    if (platform.env("GRAVEN_SKETCH_EDIT") != null) doc.sample_edit_home = app.act(.homeSpace, .{index}) catch null;
}

/// GRAVEN_SAMPLE=hex-tiles (the owner, 2026-11-30): a sheet of hexagonal
/// land tiles for a board game, printed then cut. A board 330 × 300 mm
/// filled with whole hexagons 66 mm apart, a 3 mm web of waste between
/// them; each hexagon filled with one of six placeholder terrains
/// (`examples/terrain/`, from `scripts/terrain-tiles.py`), each an
/// image fill style printed 1.5 mm past the cut; made a panel.
pub fn loadHexTilesSample() void {
    const m = &doc.state.model;
    const index = app.act(.addSketchFrom, .{ layout.model.ShapeSketch.rectangle, @as([]const u8, "Tile sheet") }) catch return;
    // Five rows of hexagons 66 mm apart (63 mm across their flats, 3 mm of
    // web between), 3 mm clear of the sheet's edge.
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "w", .expr = "336" } } }) catch {};
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "h", .expr = "310" } } }) catch {};
    const tg = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .tessellate = .{ .at = .{ .x = 0, .y = 0 }, .sides = 6, .spacing = 66, .whole = true } } }) catch return;
    if (skl.composite.objectOf(&m.sketches.items[index].sketch, tg)) |obj| {
        _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .object_prop = .{ .object = obj, .name = "gap", .value = 3 } } }) catch {};
        _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .object_prop = .{ .object = obj, .name = "margin", .value = 3 } } }) catch {};
    }
    // The terrains, each an image fill style.
    const names = [_][]const u8{ "Forest", "Field", "Hills", "Pasture", "Mountains", "Desert" };
    var styles: [names.len]layout.model.ObjectId = undefined;
    var made: usize = 0;
    for (names) |n| {
        var pb: [96]u8 = undefined;
        const path = std.fmt.bufPrint(&pb, "examples/terrain/{s}.png", .{n}) catch continue;
        const ii = canvas_images.importImageNow(path) orelse continue;
        const im = m.image_files.items[ii].*;
        styles[made] = app.act(.addFillStyle, .{n, layout.model.FillStyle{ .color = im.tint, .pattern = .{ .image = .{ .image = doc.state.model.refFor(layout.model.ImageFile, im.id), .bleed = layout.model.measure.mm(1.5) } } }}) catch continue;
        made += 1;
    }
    if (made == 0) return app.tell("The sample's images (examples/terrain/) were not found: run it from the repository's root. ");
    // Each whole hexagon filled, the terrains dealt in a fixed shuffle.
    var scratch: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer scratch.deinit();
    const sa = scratch.allocator();
    const places = blk: {
        const sk = &m.sketches.items[index].sketch;
        const t = switch (sk.geometry.items[tg].kind) {
            .tessellation => |x| x,
            else => return,
        };
        const r = skl.tessellation.tiles(sk, sa, t, false) catch return;
        break :blk r.places;
    };
    var rng = std.Random.DefaultPrng.init(0x6e7a);
    for (places) |pl| {
        const k = rng.random().uintLessThan(usize, made);
        _ = app.act(.setCurrentFill, .{styles[k]}) catch continue;
        _ = app.act(.setCellFill, .{ index, layout.figure.Fill.Cell{ .geom = tg, .i = pl.i, .j = pl.j, .k = pl.k }, true, false }) catch {};
    }
    const pi = app.act(.insertSketchPanel, .{ doc.shown_space, index, geom.Point{ .x = 0, .y = 0 } }) catch return;
    // Made from 2 mm greyboard: printed (the images, their bleed into the
    // web), then each hexagon laser cut free but for two tabs.
    const Mf = layout.model.manufacture;
    _ = app.act(.setPanelFab, .{ pi, layout.model.Fab{ .thickness = layout.model.lengthMm(2), .layers = &.{
        .{ .name = "Board", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = layout.model.measure.mm(2), .op = .{ .add = .{ .name = "greyboard", .color = .hex("#9a968e") } } },
        .{ .name = "Print", .source = .{ .fills = "" }, .surface = .base_top, .dir = .up, .depth = layout.model.measure.mm(0.02), .op = .{ .add = .{ .name = "print", .color = .hex("#b0a070") } } },
        .{ .name = "Pieces", .source = .{ .fills = "" }, .op = .subtract },
    } } }) catch {};
    const mat = app.act(.addMaterial, .{Mf.libraryMaterial("Greyboard, game board").?}) catch return;
    const printer = app.act(.addProcess, .{layout.model.process.builtin("Generic flatbed UV print, 600 dpi").?}) catch return;
    // GRAVEN_CUTTER=drag, steered or rotary: cut on that generic blade
    // cutter instead of the laser (GRAVEN_CONTEXT=process or plan: its
    // Properties shown).
    const blade = platform.env("GRAVEN_CUTTER");
    const cutter_name = if (blade) |b|
        (if (std.mem.eql(u8, b, "drag")) "Generic drag-knife cutter" else if (std.mem.eql(u8, b, "rotary")) "Generic rotary-blade cutter" else "Generic steered-knife cutter")
    else
        "Generic CO2 laser cutter";
    const cutter = app.act(.addProcess, .{layout.model.process.builtin(cutter_name).?}) catch return;
    const pid = m.panels.items[pi].id;
    _ = app.act(.addPlan, .{Mf.Plan{
        .name = "Print and cut",
        .parts = &.{.{ .panel = doc.state.model.refFor(layout.model.Face, pid), .material = doc.state.model.refFor(layout.model.manufacture.DocMaterial, mat) }},
        .operations = &.{
            .{ .name = "Print", .process = doc.state.model.refFor(layout.model.Process, printer), .targets = &.{.{ .panel = doc.state.model.refFor(layout.model.Face, pid), .layer = "Print" }} },
            .{ .name = "Cut", .process = doc.state.model.refFor(layout.model.Process, cutter), .targets = &.{.{ .panel = doc.state.model.refFor(layout.model.Face, pid), .layer = "Pieces" }}, .tabs = .{ .per_piece = 2, .width = layout.model.measure.mm(0.6) } },
        },
    }}) catch {};
    doc.hist.snapshot(m) catch {};
    doc.state.context = .{ .panel = pi };
    if (platform.env("GRAVEN_CONTEXT")) |c| {
        if (std.mem.eql(u8, c, "process")) doc.state.context = .{ .process = cutter };
        if (std.mem.eql(u8, c, "plan") and m.plans.items.len > 0) doc.state.context = .{ .plan = m.plans.items[m.plans.items.len - 1].id };
    }
    // GRAVEN_SAVE=file.gnf: the sample written there (as examples/
    // hex-tiles.gnf was made).
    if (platform.env("GRAVEN_SAVE")) |path| _ = app.writeDocument(path);
    if (platform.env("GRAVEN_SKETCH_EDIT") != null) doc.sample_edit_home = app.act(.homeSpace, .{index}) catch null;
}

/// GRAVEN_SAMPLE=eurorack (the owner, 2026-11-29): a 6 HP Eurorack front
/// panel after the Doepfer A-100 mechanics (3U: 128.5 mm tall; 6 HP:
/// 30.0 mm wide; mounting slots 3.2 mm wide, centred 3.0 mm in from the
/// top and bottom edges and 7.5 mm in from the left), for an original
/// module, "Eddy", a slow drifting modulator. A sketch made a panel: a
/// 7 mm hole for a 9 mm pot with a dial of ticks round it, a 6.2 mm hole
/// for a mini toggle, a 3.1 mm hole for a 3 mm LED, six 6 mm holes for
/// 3.5 mm jacks (inputs ringed, outputs boxed), the slots as round-rects;
/// the art inked, the labels tracks centred on their parts; made as a
/// 2 mm plate with the holes cut and the ink printed.
pub fn loadEurorackSample() void {
    const m = &doc.state.model;
    const index = app.act(.addSketchFrom, .{ layout.model.ShapeSketch.rectangle, @as([]const u8, "Eddy panel") }) catch return;
    const hp: f64 = 6.0;
    const W = hp * 5.0; // 6 HP is 30.0 mm (Doepfer's table)
    const H: f64 = 128.5;
    var wb: [16]u8 = undefined;
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "w", .expr = std.fmt.bufPrint(&wb, "{d}", .{W}) catch "30" } } }) catch {};
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "h", .expr = "128.5" } } }) catch {};
    const E = layout.model.SketchEdit;
    const Do = struct {
        fn edit(i: usize, e: E) ?u32 {
            return app.act(.editSketch, .{ i, e }) catch null;
        }
        fn circle(i: usize, x: f64, y: f64, r: f64) ?u32 {
            return edit(i, .{ .circle = .{ .c = .{ .x = x, .y = y }, .r = r } });
        }
        pub fn ink(i: usize, g: ?u32) void {
            if (g) |x| _ = app.act(.setInk, .{ i, x, true }) catch {};
        }
        fn hole(i: usize, g: ?u32) void {
            if (g) |x| _ = app.act(.setFill, .{ i, @as([]const u32, &.{x}), true, true }) catch {};
        }
        /// A round-rect's curves (its centre point left out).
        fn curves(i: usize, first: ?u32, out: *[8]u32) []const u32 {
            const sk = &doc.state.model.sketches.items[i].sketch;
            const obj = skl.composite.objectOf(sk, first orelse return &.{}) orelse return &.{};
            const grp = sk.groups.get(obj) catch return &.{};
            var n: usize = 0;
            for (grp.geometry.items) |g| {
                if (n == out.len) break;
                if (sk.geometry.items[g].kind == .point) continue;
                out[n] = g;
                n += 1;
            }
            return out[0..n];
        }
        fn roundRect(i: usize, b: geom.Box, r: f64) ?u32 {
            return edit(i, .{ .round_rect = .{ .variant = .corners, .b = b, .r = r } });
        }
    };
    // The sketch is centred on its origin: x ±15, y ±64.25.
    const x0 = -W / 2;
    const y1 = H / 2;
    // GRAVEN_PCB: the mounting slots plated (a cutout style of their own),
    // grounding the panel through its screws; the other holes the usual
    // hatch.
    const pcb_mount = platform.env("GRAVEN_PCB") != null;
    if (pcb_mount) {
        const mount = app.act(.addFillStyle, .{"Mounting", layout.model.FillStyle{ .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .{ .hatch = .{} }, .cutout = true, .finish = layout.model.manufacture.pcb_plated }}) catch null;
        if (mount) |id| _ = app.act(.setCurrentFill, .{id}) catch {};
    }
    // Mounting slots: 3.2 mm wide, 5 mm long, their centres 7.5 mm in
    // from the left and 3 mm in from the top and bottom.
    for ([_]f64{ y1 - 3, -(y1 - 3) }) |sy| {
        const sx = x0 + 7.5;
        var cs: [8]u32 = undefined;
        const g = Do.roundRect(index, .{ .x0 = sx - 2.5, .y0 = sy - 1.6, .x1 = sx + 2.5, .y1 = sy + 1.6 }, 1.6);
        const c = Do.curves(index, g, &cs);
        if (c.len > 0) _ = app.act(.setFill, .{ index, c, true, true }) catch {};
    }
    if (pcb_mount) if (app.act(.addFillStyle, .{"Hatch 45°", layout.model.FillStyle{ .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .{ .hatch = .{} }, .cutout = true }}) catch null) |h| {
        _ = app.act(.setCurrentFill, .{h}) catch {};
    };
    // The pot: a 7 mm hole for a 9 mm pot's bushing, a dial of 11 ticks
    // over 300° round it (7 o'clock to 5 o'clock, clockwise).
    const pot: geom.Point = .{ .x = 0, .y = 29 };
    Do.hole(index, Do.circle(index, pot.x, pot.y, 3.5));
    const pi = std.math.pi;
    const dial = Do.edit(index, .{ .dial = .{ .c = pot, .radii = .{ 10, 8.4, 9.0, 11.5 }, .t = .{ 1.25 * pi + pi / 12.0, -0.25 * pi - pi / 12.0 }, .large = 10, .small = 1 } });
    Do.ink(index, dial);
    // The knob's skirt, drawn where the knob will sit.
    Do.ink(index, Do.circle(index, pot.x, pot.y, 7.0));
    // Toggle (6.2 mm, a mini toggle's 1/4" bushing) left, LED (3.1 mm)
    // right, on one row.
    const row_y = 6.0;
    Do.hole(index, Do.circle(index, -7.5, row_y, 3.1));
    Do.ink(index, Do.circle(index, -7.5, row_y, 4.6));
    Do.hole(index, Do.circle(index, 7.5, row_y, 1.55));
    Do.ink(index, Do.circle(index, 7.5, row_y, 2.6));
    // A rule across, between the controls and the jacks.
    Do.ink(index, Do.edit(index, .{ .segment = .{ .a = .{ .x = x0 + 2, .y = 0.3 }, .b = .{ .x = -x0 - 2, .y = 0.3 } } }));
    // Jacks: 6 mm holes (Thonkiconn PJ398SM), two columns 15 mm apart,
    // three rows 15 mm apart. Inputs on the left ringed; outputs on the
    // right in one box.
    const jack_ys = [_]f64{ -12, -28, -44 };
    // GRAVEN_PANEL_TILES: only the top row drawn; the rest are tiles.
    const tiles_on = platform.env("GRAVEN_PANEL_TILES") != null;
    const pcb = platform.env("GRAVEN_PCB") != null;
    for (jack_ys, 0..) |jy, k| {
        if (tiles_on and k > 0) continue;
        Do.hole(index, Do.circle(index, -7.5, jy, 3.0));
        Do.ink(index, Do.circle(index, -7.5, jy, 4.4));
        Do.hole(index, Do.circle(index, 7.5, jy, 3.0));
        // GRAVEN_PCB: the outputs ringed by bare gold pads instead (a
        // solid fill the PCB plan makes exposed copper).
        if (pcb) {
            const hatch = m.currentFill();
            // The style says what the board makes there: exposed copper.
            const gold = app.act(.addFillStyle, .{"Pad", layout.model.FillStyle{ .color = .{ .r = 0xd4, .g = 0xaf, .b = 0x37 }, .pattern = .solid, .finish = layout.model.manufacture.pcb_exposed_copper }}) catch null;
            if (gold) |g| {
                _ = app.act(.setCurrentFill, .{g}) catch {};
                if (Do.circle(index, 7.5, jy, 4.4)) |c| _ = app.act(.setFill, .{ index, @as([]const u32, &.{c}), true, true }) catch {};
                if (hatch) |h| _ = app.act(.setCurrentFill, .{h}) catch {};
            }
        }
    }
    {
        var cs: [8]u32 = undefined;
        const g = Do.roundRect(index, .{ .x0 = 1.2, .y0 = -50, .x1 = 13.8, .y1 = -1.3 }, 1.5);
        for (Do.curves(index, g, &cs)) |c| Do.ink(index, c);
    }
    // The logo: two periods of a sine wave under the name, eight Bézier
    // curves in the sketch (a quarter period each, matching the sine and
    // its slope at both ends), joined end to end and inked: editable
    // geometry, its handles dragged or the curve pulled by a point on it.
    {
        const segs = sineCubics(dvui.currentWindow().arena(), 13.0, 1.4, 2, 4) catch return;
        var prev: ?u32 = null;
        for (segs) |sg| {
            var q = sg.cubic;
            for (&q) |*v| v.* = .{ .x = v.x - 6.5, .y = v.y + 46.5 };
            const g = Do.edit(index, .{ .bezier = .{ .p = q } }) orelse continue;
            Do.ink(index, g);
            if (prev) |pg| _ = Do.edit(index, .{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = pg, .role = .end }, .{ .geom = g, .role = .start } } } } });
            prev = g;
        }
    }
    const pi_panel = app.act(.insertSketchPanel, .{ doc.shown_space, index, geom.Point{ .x = W / 2, .y = H / 2 } }) catch return;
    _ = app.act(.renamePanel, .{ pi_panel, @as([]const u8, "Eddy") }) catch {};
    // Its ink area: 7 mm clear of the top and bottom edges (where the
    // rails and the screw heads are), 1.5 mm of the sides.
    _ = app.act(.setPanelMargins, .{ pi_panel, layout.model.Sides{ .left = layout.model.measure.mm(1.5), .right = layout.model.measure.mm(1.5), .top = layout.model.measure.mm(7), .bottom = layout.model.measure.mm(7) } }) catch {};
    // Legends sit close to their parts on a panel this narrow: the ink
    // and the holes keep text 0.4 mm off, not 1 mm.
    for (m.panels.items[pi_panel].content.art.items, 0..) |a, k| {
        if (a.sketch_ink) _ = app.act(.setArtWrap, .{ pi_panel, k, a.wrap, @as(f64, 0.4) }) catch {};
    }
    // Labels: tracks centred over their parts (panel frame: its lower
    // left at 0, 0; a track's origin its top left).
    const title = app.act(.addStyle, .{ "Module name", layout.model.StyleSize{ .cap_height = 3.6 } }) catch return;
    const small = app.act(.addStyle, .{ "Panel label", layout.model.StyleSize{ .cap_height = 1.8 } }) catch return;
    const P = layout.model.Parent{ .panel = pi_panel };
    const Label = struct {
        fn put(p: layout.model.Parent, name: []const u8, style: layout.model.StyleId, cap: f64, cx: f64, base: f64, w: f64, text: []const u8) void {
            const pitch = cap * 1.9;
            // Through history, as every step a sample takes, so the part
            // it saves opens again (GRAVEN_SAVE).
            const r = app.act(.addTracks, .{ p, .{ .name = name, .origin = .{ .x = cx - w / 2, .y = base + cap * 1.35 }, .style = style, .count = 1, .length = w / pitch, .pitch = pitch } }) catch return;
            _ = app.act(.setTrackFlow, .{ p, r, layout.model.Align.centre, @as(f64, 0), @as(f64, 0) }) catch {};
            _ = app.act(.insertRun, .{ p, r, @as(usize, 0), layout.model.Run{ .style = m.refFor(layout.model.TextStyle, style), .content = text } }) catch {};
        }
    };
    const cx = W / 2;
    const yy = H / 2;
    Label.put(P, "Name", title, 3.6, cx, yy + 51, 26, "EDDY");
    Label.put(P, "Rate", small, 1.8, cx, yy + 41.5, 20, "RATE");
    Label.put(P, "Shape", small, 1.8, cx - 7.5, yy + row_y + 4.6 + 1.6, 13, "SHAPE");
    Label.put(P, "Phase", small, 1.8, cx + 7.5, yy + row_y + 4.6 + 1.6, 13, "PHASE");
    const ins = [_][]const u8{ "CV", "SYNC", "HOLD" };
    const outs = [_][]const u8{ "SINE", "SQUARE", "DRIFT" };
    for (jack_ys, ins, outs, 0..) |jy, a, b, k| {
        if (tiles_on and k > 0) continue;
        Label.put(P, if (tiles_on) "Label" else a, small, 1.8, cx - 7.5, yy + jy + 4.4 + 1.6, 13, a);
        Label.put(P, if (tiles_on) "Label" else b, small, 1.8, cx + 7.5, yy + jy + 4.4 + 1.6, 11, b);
    }
    // GRAVEN_PANEL_TILES=1 (the owner, 2026-12-09: a hole, its art and
    // its label move together): the top input and output jacks made
    // tiles from their areas (Make tile from an area), the other two of
    // each those tiles' prototypes placed where theirs were, their own
    // drawing and labels gone.
    if (tiles_on) panelTiles(pi_panel, cx, yy, &jack_ys, &ins, &outs);
    Label.put(P, "In", small, 1.8, cx - 7.5, yy - 56, 13, "IN");
    Label.put(P, "Out", small, 1.8, cx + 7.5, yy - 56, 11, "OUT");
    // Made as a 2 mm aluminium plate: the holes cut through, the ink and
    // the text printed on its face.
    _ = app.act(.setPanelFab, .{ pi_panel, layout.model.Fab{ .thickness = layout.model.lengthMm(2), .layers = &.{
        .{ .name = "Plate", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = layout.model.measure.mm(2), .op = .{ .add = .{ .name = "aluminium", .color = .hex("#c9ccd0") } } },
        .{ .name = "Holes", .source = .cutouts, .op = .subtract },
        .{ .name = "Ink", .source = .{ .ink = "" }, .depth = layout.model.measure.mm(0.05), .op = .{ .inlay = .{ .name = "black", .color = .hex("#1e1e1e") } } },
        .{ .name = "Text", .source = .{ .text = "" }, .depth = layout.model.measure.mm(0.05), .op = .{ .inlay = .{ .name = "black", .color = .hex("#1e1e1e") } } },
    } } }) catch {};
    // GRAVEN_PCB=1 (the owner, 2026-12-09: a panel made as a PCB): a
    // 1.6 mm board in black solder mask, its ink and text silkscreen,
    // the output jacks' pads exposed copper, a plan made by a board house
    // (its Gerbers and drill file in one ZIP; GRAVEN_PLAN_WRITE writes
    // them).
    if (pcb) {
        // GRAVEN_PCB=green, blue, red, white or yellow: that mask colour
        // (else black).
        const mask = platform.env("GRAVEN_PCB").?;
        _ = manufacture_view.makeAsPcb(pi_panel, if (std.mem.eql(u8, mask, "1")) "black" else mask);
    }
    // GRAVEN_CUTTER=drag, steered or rotary: the panel cut from 1.5 mm
    // greyboard on that blade cutter, a plan for it (GRAVEN_CONTEXT=plan:
    // its Properties; Check this plan then shows its small holes and tight
    // curves).
    if (platform.env("GRAVEN_CUTTER")) |b| {
        const Mf = layout.model.manufacture;
        var f = m.panels.items[pi_panel].part.fab;
        f.thickness = layout.model.lengthMm(1.5);
        const ls = std.heap.smp_allocator.dupe(layout.model.FabLayer, f.layers) catch return;
        for (ls) |*l| if (l.depth != null and std.mem.eql(u8, l.name, "Plate")) {
            l.depth = layout.model.measure.mm(1.5);
        };
        f.layers = ls;
        _ = app.act(.setPanelFab, .{ pi_panel, f }) catch {};
        const name = if (std.mem.eql(u8, b, "drag")) "Generic drag-knife cutter" else if (std.mem.eql(u8, b, "rotary")) "Generic rotary-blade cutter" else "Generic steered-knife cutter";
        const mat = app.act(.addMaterial, .{Mf.libraryMaterial("Greyboard, game board").?}) catch return;
        const cutter = app.act(.addProcess, .{layout.model.process.builtin(name).?}) catch return;
        const pid = m.panels.items[pi_panel].id;
        const plan = app.act(.addPlan, .{Mf.Plan{
            .name = "Cut from card",
            .parts = &.{.{ .panel = doc.state.model.refFor(layout.model.Face, pid), .material = doc.state.model.refFor(layout.model.manufacture.DocMaterial, mat) }},
            .operations = &.{
                .{ .name = "Cut", .process = doc.state.model.refFor(layout.model.Process, cutter), .targets = &.{ .{ .panel = doc.state.model.refFor(layout.model.Face, pid), .layer = "Plate" }, .{ .panel = doc.state.model.refFor(layout.model.Face, pid), .layer = "Holes" } } },
            },
        }}) catch return;
        _ = plan;
    }
    doc.hist.snapshot(m) catch {};
    doc.state.context = .{ .panel = pi_panel };
    // GRAVEN_PANEL_TILES=chosen: its last panel tile chosen; explode: that
    // tile exploded into a group, the group chosen; again: that group
    // made a tile again (Make tile on a group), chosen.
    if (platform.env("GRAVEN_PANEL_TILES")) |v| if (!std.mem.eql(u8, v, "1")) {
        const ts = m.panels.items[pi_panel].content.tiles.items;
        if (ts.len > 0) doc.state.context = .{ .tile = layout.model.refId(ts[ts.len - 1].tile) };
        if (ts.len > 0 and !std.mem.eql(u8, v, "chosen")) {
            const g = app.act(.explodePanelTile, .{layout.model.refId(ts[ts.len - 1].tile)}) catch return;
            doc.state.context = .{ .group = g };
            if (std.mem.eql(u8, v, "again")) {
                const t = app.act(.makeTileFromGroup, .{ g, @as([]const u8, "Drift jack") }) catch return;
                doc.state.context = .{ .tile = t };
            }
        }
    };
    if (platform.env("GRAVEN_CONTEXT")) |c| if (std.mem.eql(u8, c, "plan") and m.plans.items.len > 0) {
        doc.state.context = .{ .plan = m.plans.items[m.plans.items.len - 1].id };
    };
    doc.state.view.fit = .{ .x0 = -10, .y0 = -5, .x1 = W + 10, .y1 = H + 5 };
    // GRAVEN_SAVE=file.gnf: the sample written there (as examples/
    // eurorack.gnf was made).
    if (platform.env("GRAVEN_SAVE")) |path| _ = app.writeDocument(path);
}

/// The Eddy panel's jacks as panel tiles (see `loadEurorackSample`).
fn panelTiles(pi: usize, cx: f64, yy: f64, ys: []const f64, ins: []const []const u8, outs: []const []const u8) void {
    const m = &doc.state.model;
    var protos: [2]layout.model.PrototypeId = .{ .none, .none };
    for ([_]f64{ -7.5, 7.5 }, [_][]const u8{ "Input jack", "Output jack" }, 0..) |dx, name, side| {
        // The top jack, its ring and its label.
        const c: geom.Point = .{ .x = cx + dx, .y = yy + ys[0] };
        const area: geom.Box = .{ .x0 = c.x - 6.5, .x1 = c.x + 6.5, .y0 = c.y - 5, .y1 = c.y + 9.5 };
        const t = app.act(.makePanelTile, .{ pi, area, @as([]const u8, name) }) catch |e| {
            std.log.warn("make tile: {s}", .{@errorName(e)});
            return;
        };
        protos[side] = m.tileConst(t).protoId();
        // The others: a tile of the same prototype in each place.
        const labels = if (side == 0) ins else outs;
        for (ys[1..], labels[1..]) |jy, text| {
            // Where its area's middle would be: the tile's origin, as
            // the first's is its area's.
            const at: geom.Point = .{ .x = cx + dx, .y = yy + jy + (area.y0 + area.y1) / 2 - c.y };
            const n = app.act(.placePanelTile, .{ pi, protos[side], at }) catch continue;
            const proto = m.proto(protos[side]);
            if (proto.tracks.items.len > 0) _ = app.act(.setTrackText, .{ n, proto.tracks.items[0].name, text }) catch {};
        }
    }
}

/// GRAVEN_SAMPLE=faces: one sketch of a plate, a disc and a triangle, made
/// into a panel each, text on the plate. GRAVEN_FACE_OPEN=1: then the
/// plate's top taken away, so its panel is on a face that is open (kept,
/// and flagged).
/// A track of text whose outline is drawn by hand (its lower corners drawn
/// in, a corner cut), and a placed figure with one its ink reaches past
/// (GRAVEN_FACE_OPEN=1: the track's outline opened).
pub fn loadOutlinesSample() void {
    const m = &doc.state.model;
    const here: layout.model.Parent = .{ .space = doc.shown_space };
    const style = app.labelStyle() catch return;
    const pitch = 6.0;
    const r = app.act(.addTracks, .{ here, .{ .name = "Text", .origin = .{ .x = 0, .y = 60 }, .style = style, .count = 9, .length = 80.0 / pitch, .pitch = pitch } }) catch return;
    app.act(.insertRun, .{ here, r, @as(usize, 0), .{ .style = m.refFor(layout.model.TextStyle, style), .content = "A track has an outline of its own, a box until it is drawn by hand. Here its lower corners are drawn in, and its lines are set as wide as the outline lets them be. The sketch it is drawn in may be edited like any other, and the text follows." } }) catch {};
    const id = m.regionsIn(here)[r].id;
    const pull = struct {
        fn f(sketch: usize, from: geom.Point, to: geom.Point) void {
            const sk = &doc.state.model.sketches.items[sketch].sketch;
            for (0..sk.geometry.items.len) |gi| {
                const p: layout.model.sketch_.PointRef = .{ .geom = @intCast(gi), .role = .start };
                const at = sk.point(p) catch continue;
                if (std.math.hypot(at.x - from.x, at.y - from.y) > 0.01) continue;
                _ = app.act(.editSketch, .{ sketch, layout.model.SketchEdit{ .drag = .{ .p = p, .to = to } } }) catch {};
                return;
            }
        }
    }.f;
    const si = app.act(.drawOutline, .{id}) catch return;
    const b = m.regionsIn(here)[r].softArea(.{ .x = 0, .y = 0 });
    pull(si, .{ .x = b.x0, .y = b.y0 }, .{ .x = b.x0 + 25, .y = b.y0 });
    pull(si, .{ .x = b.x1, .y = b.y0 }, .{ .x = b.x1 - 25, .y = b.y0 });
    if (platform.env("GRAVEN_FACE_OPEN") != null) {
        const face = m.regionsIn(here)[r].outline.?.on.face orelse return;
        _ = app.act(.editSketch, .{ si, layout.model.SketchEdit{ .remove = m.sketches.items[si].sketch.named_faces.items[face].pieces.items[0].geom } }) catch {};
    }
    // A figure: a sketch's drawing, its outline drawn in too far.
    const index = app.act(.addSketchSpace, .{@as([]const u8, "Badge")}) catch return;
    const ring = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 15 } } }) catch return;
    _ = app.act(.setInk, .{ index, ring, true }) catch {};
    const fi = m.sketchFigure(m.sketches.items[index].id) orelse return;
    const pl = app.act(.placeFigure, .{ doc.shown_space, fi, geom.Point{ .x = 95, .y = 20 }, @as(f64, 30), m.spaces.items[doc.shown_space].baseLayer() }) catch return;
    const fp = m.spaces.items[doc.shown_space].figure_places.items[pl];
    const oi = app.act(.drawOutline, .{fp.id}) catch return;
    const g = layout.model.measure.mmOf(fp.margin);
    pull(oi, .{ .x = -g, .y = -g }, .{ .x = 9, .y = 9 });
    doc.state.context = .{ .figure_place = .{ .space = doc.shown_space, .index = pl } };
}

pub fn loadFacesSample() void {
    const index = app.act(.addShapeSketch, .{layout.model.ShapeSketch.rectangle}) catch return;
    const edit = struct {
        fn f(i: usize, e: layout.model.SketchEdit) u32 {
            return app.act(.editSketch, .{ i, e }) catch 0;
        }
    }.f;
    _ = edit(index, .{ .param = .{ .name = "w", .expr = "70" } });
    _ = edit(index, .{ .param = .{ .name = "h", .expr = "30" } });
    _ = edit(index, .{ .circle = .{ .c = .{ .x = 60, .y = 0 }, .r = 15 } });
    const hole = edit(index, .{ .circle = .{ .c = .{ .x = 60, .y = 0 }, .r = 4 } });
    const c = [_]geom.Point{ .{ .x = 85, .y = -15 }, .{ .x = 115, .y = -15 }, .{ .x = 100, .y = 15 } };
    for (0..3) |i| _ = edit(index, .{ .segment = .{ .a = c[i], .b = c[(i + 1) % 3] } });
    const m = &doc.state.model;
    const sk = &m.sketches.items[index].sketch;
    var top: ?u32 = null;
    for (sk.geometry.items, 0..) |g, gi| {
        if (g.removed or g.reference or g.construction or gi == hole) continue;
        if (g.kind != .segment and g.kind != .circle) continue;
        _ = app.act(.setInk, .{ index, @as(u32, @intCast(gi)), true }) catch {};
        if (g.kind != .segment) continue;
        const a = sk.point(.{ .geom = @intCast(gi), .role = .start }) catch continue;
        const b = sk.point(.{ .geom = @intCast(gi), .role = .end }) catch continue;
        if (a.y > 14 and b.y > 14 and a.x < 40) top = @intCast(gi);
    }
    const pi = app.act(.insertSketchPanel, .{ doc.shown_space, index, geom.Point{ .x = 0, .y = 0 } }) catch return;
    const style = app.labelStyle() catch return;
    const pitch = 6.0;
    const r = app.act(.addTracks, .{ .{ .panel = pi }, .{ .name = "Text", .origin = .{ .x = 6, .y = 22 }, .style = style, .count = 3, .length = 58.0 / pitch, .pitch = pitch } }) catch return;
    app.act(.insertRun, .{ layout.model.Parent{ .panel = pi }, r, @as(usize, 0), .{ .style = m.refFor(layout.model.TextStyle, style), .content = "Three panels from one sketch, each on a face of it." } }) catch {};
    // The disc filled, the triangle hatched, the plate not.
    if (app.act(.addFillStyle, .{ "Copper", layout.model.FillStyle{ .color = .hex("#d98a4e"), .pattern = .solid } })) |id| app.act(.setFaceFill, .{ pi + 1, id }) catch {} else |_| {}
    if (app.act(.addFillStyle, .{ "Hatch", layout.model.FillStyle{ .color = .hex("#3c6e8f"), .pattern = .{ .hatch = .{ .angle = layout.model.measure.deg(45), .spacing = layout.model.measure.mm(2), .width = layout.model.measure.mm(0.4) } } } })) |id| app.act(.setFaceFill, .{ pi + 2, id }) catch {} else |_| {}
    if (platform.env("GRAVEN_FACE_OPEN") != null) if (top) |g| {
        _ = edit(index, .{ .remove = g });
    };
    doc.state.context = .{ .panel = pi };
}

pub fn loadSketchPanelSample() void {
    const index = app.act(.addShapeSketch, .{layout.model.ShapeSketch.rectangle}) catch return;
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "w", .expr = "70" } } }) catch {};
    _ = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "h", .expr = "30" } } }) catch {};
    // A ring round a switch's hole (a cutout fill), right of the text.
    const ring = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = 22, .y = 0 }, .r = 7 } } }) catch return;
    const hole = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = 22, .y = 0 }, .r = 3.5 } } }) catch return;
    const sk = &doc.state.model.sketches.items[index].sketch;
    for (sk.geometry.items, 0..) |g, gi| {
        if (g.removed or g.reference or g.construction) continue;
        if (g.kind == .segment) _ = app.act(.setInk, .{ index, @as(u32, @intCast(gi)), true }) catch {};
    }
    // The ring in a dashed pen.
    if (app.act(.addStrokeStyle, .{ "Dashed", layout.figure.Stroke{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = layout.model.measure.mm(0.4), .cap = .round, .join = .round, .dash = &.{ 1.2, 1.2 } } })) |id| {
        _ = app.act(.setCurrentStroke, .{id}) catch {};
    } else |_| {}
    _ = app.act(.setInk, .{ index, ring, true }) catch {};
    _ = app.act(.setFill, .{ index, @as([]const u32, &.{hole}), true, true }) catch {};
    // GRAVEN_SAMPLE=sketch-fab: the ring filled red round the hole.
    if (sample_fab) if (app.act(.addFillStyle, .{"Red", layout.model.FillStyle{ .color = .hex("#d03030"), .pattern = .solid }})) |id| {
        _ = app.act(.setCurrentFill, .{id}) catch {};
        _ = app.act(.setFill, .{ index, @as([]const u32, &.{ring}), false, true }) catch {};
    } else |_| {};
    const style = app.labelStyle() catch return;
    // A caption on the ring, made in the sketch's own space: the panel
    // shows it too.
    if (app.act(.homeSpace, .{index})) |home| {
        const view = doc.state.model.spaces.items[home].sketch_views.items[0].id;
        if (app.act(.addCaption, .{ view, layout.model.sketch_.caption.From{ .curve = ring }, style, 4.0, 20.0 })) |cap| {
            _ = app.act(.insertText, .{ cap.parent, cap.region, .{ .index = 0 }, "Power", style }) catch {};
        } else |_| {}
    } else |_| {}
    // GRAVEN_SAMPLE=connections: a Dubins path from the ring's lower right
    // to a point below and right of it, arriving as it runs (not level),
    // the style's end a dot: both ends' marks with the line stopping at
    // them.
    if (sample_connections) connections: {
        const al = doc.state.model.arena.allocator();
        const th = -std.math.pi / 3.0;
        const id = doc.state.model.sketches.items[index].id;
        const to = sk.addPoint(al, .{ .x = 31, .y = -11 }, true) catch break :connections;
        _ = sk.addConstraint(al, .{ .kind = .{ .fixed = .{ .p = .{ .geom = to, .role = .point }, .at = .{ .x = 31, .y = -11 } } } }) catch break :connections;
        const from: layout.model.sketch_.connector.From = .{ .free = .{ .at = .{ .x = 22 + 7 * @cos(th), .y = 7 * @sin(th) }, .angle = th } };
        _ = app.act(.addConnection, .{ id, from, @as(?layout.model.sketch_.PointRef, .{ .geom = to, .role = .point }), layout.model.sketch_.connector.Kind.dubins }) catch break :connections;
        const sk_c = &doc.state.model.sketches.items[index].sketch;
        const k = sk_c.connectors.items[sk_c.connectors.items.len - 1];
        var cs = doc.state.model.connectorStyleOf(@fromBackingInt(@intCast(k.style)));
        cs.end = .dot;
        _ = app.act(.setConnectorStyle, .{cs}) catch {};
    }
    const pi = app.act(.insertSketchPanel, .{ doc.shown_space, index, geom.Point{ .x = 0, .y = 0 } }) catch return;
    // Text across the panel, flowing round the ring.
    const pitch = 6.0;
    const r = app.act(.addTracks, .{ .{ .panel = pi }, .{ .name = "Text", .origin = .{ .x = 4, .y = 25 }, .style = style, .count = 3, .length = 62.0 / pitch, .pitch = pitch } }) catch return;
    app.act(.insertRun, .{ layout.model.Parent{ .panel = pi }, r, @as(usize, 0), .{ .style = doc.state.model.refFor(layout.model.TextStyle, style), .content = "Text on a panel cut from a sketch flows round its ink." } }) catch {};
    doc.state.context = .{ .panel = pi };
    // GRAVEN_SAMPLE=sketch-fab: made as a plate, its fills and then its
    // ink (over them, as drawn) inlaid in their colours, its hole cut
    // through.
    if (sample_fab) _ = app.act(.setPanelFab, .{ pi, layout.model.Fab{ .thickness = layout.model.lengthMm(2), .layers = &.{
        .{ .name = "Plate", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = layout.model.measure.mm(2), .op = .{ .add = .{ .name = "white", .color = .hex("#f2f2f2") } } },
        .{ .name = "Hole", .source = .cutouts, .op = .subtract },
        .{ .name = "Fills", .source = .{ .fills = "" }, .depth = layout.model.measure.mm(0.4), .op = .{ .inlay = .{ .name = "red", .color = .hex("#d03030") } } },
        .{ .name = "Ink", .source = .{ .ink = "" }, .depth = layout.model.measure.mm(0.4), .op = .{ .inlay = .{ .name = "black", .color = .hex("#1e1e1e") } } },
        .{ .name = "Text", .source = .{ .text = "" }, .depth = layout.model.measure.mm(0.4), .op = .{ .inlay = .{ .name = "black", .color = .hex("#1e1e1e") } } },
    } } }) catch {};
    // GRAVEN_SAMPLE=sketch-texts: its caption's text from a text sheet,
    // German shown, the sheet open beside the canvas.
    if (sample_texts) if (app.act(.makeTextSheet, .{ "Texts", @as([]const []const u8, &.{ "de", "fr" }) })) |id| {
        _ = app.act(.setSheetCell, .{ id, @as(usize, 1), @as(usize, 2), @as([]const u8, "Ein/Aus") }) catch {};
        _ = app.act(.setSheetShown, .{ id, @as(usize, 2) }) catch {};
        doc.open_texts_sheet = id;
    } else |_| {};
    doc.state.view.cx = 0;
    doc.state.view.cy = 0;
    doc.state.view.ppm = 14;
    doc.state.view.fit = null;
    // GRAVEN_SKETCH_EDIT=1: its sketch being edited, in its own space.
    if (platform.env("GRAVEN_SKETCH_EDIT") != null) doc.sample_edit_home = doc.state.model.homeOf(doc.state.model.sketches.items[index].id);
}

pub var sample_pick_picture = false;

/// GRAVEN_SAMPLE=drawing-panel: a sketch in its own space with a drawing
/// (a ring and a cross inked), and a plain panel on the canvas with text;
/// Insert figure ready with that drawing, to drag onto the panel.
pub fn loadDrawingPanelSample() void {
    const index = app.act(.addSketchSpace, .{@as([]const u8, "Badge")}) catch return;
    const ring = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } } }) catch return;
    const a = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .segment = .{ .a = .{ .x = -6, .y = -6 }, .b = .{ .x = 6, .y = 6 } } } }) catch return;
    const b = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .segment = .{ .a = .{ .x = -6, .y = 6 }, .b = .{ .x = 6, .y = -6 } } } }) catch return;
    for ([_]u32{ ring, a, b }) |g| _ = app.act(.setInk, .{ index, g, true }) catch {};
    const pi = app.act(.placePanel, .{ "Plate", layout.model.Face{ .space = doc.state.model.spaceRef(0), .w = layout.model.measure.mm(90), .h = layout.model.measure.mm(50) }, geom.Point{ .x = 0, .y = 0 } }) catch return;
    const style = app.labelStyle() catch return;
    const pitch = 6.0;
    const r = app.act(.addTracks, .{ .{ .panel = pi }, .{ .name = "Text", .origin = .{ .x = 4, .y = 44 }, .style = style, .count = 6, .length = 82.0 / pitch, .pitch = pitch } }) catch return;
    app.act(.insertRun, .{ layout.model.Parent{ .panel = pi }, r, @as(usize, 0), .{ .style = doc.state.model.refFor(layout.model.TextStyle, style), .content = "A drawing from a sketch, placed on a plain panel as its art: the text flows round it, and it follows the sketch when the sketch's changes are accepted." } }) catch {};
    if (doc.state.model.sketchFigure(doc.state.model.sketches.items[index].id)) |fi| {
        doc.insert_figure = doc.state.model.figures.items[fi].id;
        doc.state.tool = .insert_figure;
    }
    doc.state.context = .{ .panel = pi };
    doc.state.view.cx = 45;
    doc.state.view.cy = 25;
    doc.state.view.ppm = 9;
    doc.state.view.fit = null;
}

/// GRAVEN_SAMPLE=transforms: a sketch's drawing placed on a panel four
/// times, as made, turned 30°, skewed 20° along x and mirrored and
/// stretched, each about its centre; text flows round their boxes. The
/// turned one is chosen.
pub fn loadTransformsSample() void {
    const index = app.act(.addSketchSpace, .{@as([]const u8, "Badge")}) catch return;
    const ring = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } } }) catch return;
    const a = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .segment = .{ .a = .{ .x = -6, .y = -6 }, .b = .{ .x = 6, .y = 6 } } } }) catch return;
    const b = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .segment = .{ .a = .{ .x = -6, .y = 6 }, .b = .{ .x = 6, .y = -2 } } } }) catch return;
    for ([_]u32{ ring, a, b }) |g| _ = app.act(.setInk, .{ index, g, true }) catch {};
    const m = &doc.state.model;
    const pi = m.addPanel("Plate", 130, 50) catch return;
    const fi = m.sketchFigure(m.sketches.items[index].id) orelse return;
    const xfs = [_]geom.Transform{
        .{},
        .{ .rotate = 30.0 * std.math.pi / 180.0 },
        .{ .skew_x = 20.0 * std.math.pi / 180.0 },
        .{ .scale_x = -1, .scale_y = 0.6, .rotate = -15.0 * std.math.pi / 180.0 },
    };
    var chosen: usize = 0;
    for (xfs, 0..) |xf, k| {
        const ai = app.act(.placeFigureOnPanel, .{ pi, fi, geom.Point{ .x = 8 + 30 * @as(f64, @floatFromInt(k)), .y = 20 }, @as(f64, 22) }) catch return;
        m.panels.items[pi].content.art.items[ai].holds = .{ .x = .mid, .y = .mid };
        _ = app.act(.setTransform, .{ m.panels.items[pi].content.art.items[ai].id, .of(xf) }) catch {};
        if (k == 1) chosen = ai;
    }
    doc.state.context = .{ .art = .{ .panel = pi, .index = chosen } };
    doc.state.view.fit = .{ .x0 = -5, .y0 = -5, .x1 = 135, .y1 = 55 };
}

/// GRAVEN_SAMPLE=turned: transforms that carry what they hold: a panel
/// turned with its text, figure, grid and hole; a group of two shapes and a
/// track, turned and skewed whole; a placed figure skewed; a sketch's view
/// turned. The group is chosen.
pub fn loadTurnedSample() void {
    const m = &doc.state.model;
    const deg = layout.model.measure.deg;
    const space = doc.shown_space;
    const layer = m.spaces.items[space].baseLayer();
    const here: Parent = .{ .space = space };
    const index = app.act(.addSketchSpace, .{@as([]const u8, "Badge")}) catch return;
    const ring = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 10 } } }) catch return;
    const a = app.act(.editSketch, .{ index, layout.model.SketchEdit{ .segment = .{ .a = .{ .x = -6, .y = -6 }, .b = .{ .x = 6, .y = 6 } } } }) catch return;
    for ([_]u32{ ring, a }) |g| _ = app.act(.setInk, .{ index, g, true }) catch {};
    const fi = m.sketchFigure(m.sketches.items[index].id) orelse return;
    const style = app.labelStyle() catch return;

    const pi = app.act(.addShape, .{ space, .none, .rect, geom.Box{ .x0 = 0, .y0 = 0, .x1 = 80, .y1 = 50 }, 6 }) catch return;
    app.act(.setPanelPromoted, .{ pi, true }) catch return;
    const on: Parent = .{ .panel = pi };
    const t = app.act(.addTracks, .{ on, .{ .name = "Text", .origin = .{ .x = 6, .y = 44 }, .style = style, .count = 4, .length = 44.0 / 6.0, .pitch = 6 } }) catch return;
    app.act(.insertRun, .{ on, t, @as(usize, 0), .{ .style = m.refFor(layout.model.TextStyle, style), .content = "Set as made, then turned whole with its panel." } }) catch {};
    _ = app.act(.placeFigureOnPanel, .{ pi, fi, geom.Point{ .x = 54, .y = 24 }, @as(f64, 20) }) catch {};
    _ = app.act(.addGrid, .{ on, geom.Point{ .x = 10, .y = 14 }, .{ .cols = 5, .rows = 2, .pitch_x = layout.model.measure.mm(8), .pitch_y = layout.model.measure.mm(8) } }) catch {};
    app.act(.setTransform, .{ m.panels.items[pi].id, .{ .rotate = deg(20) } }) catch {};

    var ids: [3]ObjectId = undefined;
    for (0..2) |k| {
        const x = 110 + 30 * @as(f64, @floatFromInt(k));
        const s = app.act(.addShape, .{ space, .none, .round_rect, geom.Box{ .x0 = x, .y0 = 30, .x1 = x + 24, .y1 = 50 }, 6 }) catch return;
        ids[k] = m.panels.items[s].id;
    }
    const words = app.act(.addTracks, .{ here, .{ .name = "Words", .origin = .{ .x = 110, .y = 24 }, .style = style, .count = 1, .length = 9, .pitch = 6 } }) catch return;
    app.act(.insertRun, .{ here, words, @as(usize, 0), .{ .style = m.refFor(layout.model.TextStyle, style), .content = "Turned as one" } }) catch {};
    ids[2] = m.regionsIn(here)[words].id;
    const g = app.act(.makeGroup, .{ @as([]const ObjectId, &ids), @as([]const u8, "Pair") }) catch return;
    app.act(.setTransform, .{ g, .{ .rotate = deg(-12), .skew_x = deg(15) } }) catch {};

    const f = app.act(.placeFigure, .{ space, fi, geom.Point{ .x = 10, .y = -45 }, @as(f64, 30), layer }) catch return;
    app.act(.setTransform, .{ m.spaces.items[space].figure_places.items[f].id, .{ .skew_x = deg(25), .scale_y = 0.6 } }) catch {};
    const v = app.act(.addSketchView, .{ space, index, geom.Point{ .x = 80, .y = -30 } }) catch return;
    app.act(.setTransform, .{ m.spaces.items[space].sketch_views.items[v].id, .{ .rotate = deg(30), .scale_x = 1.5 } }) catch {};
    doc.state.context = .{ .group = g };
    doc.state.view.fit = .{ .x0 = -30, .y0 = -55, .x1 = 185, .y1 = 85 };
}

/// GRAVEN_SAMPLE=faults: a plate with two arrays of rounded-rectangle
/// holes, the top one's corner radius over half the holes' height (each
/// instance solves inside out), the bottom one spaced closer than the
/// holes are wide (neighbours overlap): problems to see and fix.
pub fn loadFaultsSample() void {
    const m = &doc.state.model;
    const pi = m.addPanel("Plate", 70, 40) catch return;
    const key = m.addPrototype("Hole", .{}) catch return;
    const rr = app.act(.addShapeSketch, .{layout.model.ShapeSketch.rounded_rectangle}) catch return;
    const sk = m.sketches.items[rr].id;
    const top = m.addGrid(.{ .panel = pi }, .{ .x = 14, .y = 28 }, .{ .cols = 4, .rows = 1, .pitch_x = layout.model.measure.mm(14), .pitch_y = layout.model.measure.mm(12) }) catch return;
    _ = m.addStamp(.{ .panel = pi }, top, .{ .name = "Holes", .prototype = m.protoRef(key), .role = .hole, .w = layout.model.measure.mm(9.5), .h = layout.model.measure.mm(8.5), .sketch = m.refFor(layout.model.SketchItem, sk), .params = &.{.{ .name = "r", .value = 4.5 }} }) catch return;
    _ = m.fillGrid(.{ .panel = pi }, top, 0) catch return;
    const low = m.addGrid(.{ .panel = pi }, .{ .x = 14, .y = 12 }, .{ .cols = 5, .rows = 1, .pitch_x = layout.model.measure.mm(9), .pitch_y = layout.model.measure.mm(12) }) catch return;
    _ = m.addStamp(.{ .panel = pi }, low, .{ .name = "Holes", .prototype = m.protoRef(key), .role = .hole, .w = layout.model.measure.mm(9.5), .h = layout.model.measure.mm(8.5), .sketch = m.refFor(layout.model.SketchItem, sk), .params = &.{.{ .name = "r", .value = 2 }} }) catch return;
    _ = m.fillGrid(.{ .panel = pi }, low, 0) catch return;
    doc.hist.snapshot(m) catch {};
    doc.state.context = .{ .panel = pi };
    doc.state.view.fit = .{ .x0 = -5, .y0 = -5, .x1 = 75, .y1 = 45 };
}

/// GRAVEN_SAMPLE=sequence (the owner, 2026-12-12): tiles numbered by
/// their place in a grid and in a track, their labels read from a
/// worksheet by that number: tile n's "label" from B(n+1), its "word"
/// from C(n+1). No column of cell addresses in the sheet.
pub fn loadSequenceSample() void {
    const m = &doc.state.model;
    const pi = m.addPanel("Keypad", 70, 60) catch return;
    const ws = m.addWorksheet("Labels", 3, 7) catch return;
    const labels = [_][2][]const u8{ .{ "7", "seven" }, .{ "8", "eight" }, .{ "9", "nine" }, .{ "4", "four" }, .{ "5", "five" }, .{ "6", "six" } };
    var edits: [labels.len * 2 + 2]layout.model.sheet_block_.Edit = undefined;
    edits[0] = .{ .cell = .{ .row = 0, .col = 1, .text = "Label" } };
    edits[1] = .{ .cell = .{ .row = 0, .col = 2, .text = "Word" } };
    for (labels, 0..) |l, i| {
        edits[2 + i * 2] = .{ .cell = .{ .row = @intCast(i + 1), .col = 1, .text = l[0] } };
        edits[3 + i * 2] = .{ .cell = .{ .row = @intCast(i + 1), .col = 2, .text = l[1] } };
    }
    m.applySheetBlock(ws, &edits) catch return;
    const style = m.addStyle("Key label", .{ .cap_height = 3 }) catch .none;
    const small = m.addStyle("Key word", .{ .cap_height = 1.3 }) catch .none;
    const p = m.addPrototype("Button", .{
        .body_inset = .{ .left = layout.model.measure.mm(0.5), .right = layout.model.measure.mm(0.5), .top = layout.model.measure.mm(0.5), .bottom = layout.model.measure.mm(0.5) },
        .face_inset = .{ .left = layout.model.measure.mm(1), .right = layout.model.measure.mm(1), .top = layout.model.measure.mm(1), .bottom = layout.model.measure.mm(1) },
        .tracks = &.{
            .{ .name = "label", .style = m.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .bottom = layout.model.measure.mm(4) } }, .sequence = .{ .sheet = doc.state.model.refFor(layout.model.LegendSheet, ws), .row = 1, .col = 1 } },
            .{ .name = "word", .style = m.refFor(layout.model.TextStyle, small), .alignment = .centre, .place = .{ .inset = .{ .top = layout.model.measure.mm(7) } }, .sequence = .{ .sheet = doc.state.model.refFor(layout.model.LegendSheet, ws), .row = 1, .col = 2 } },
        },
    }) catch return;
    const g = m.addGrid(.{ .panel = pi }, .{ .x = 15, .y = 50 }, .{ .cols = 3, .rows = 2, .pitch_x = layout.model.measure.mm(14), .pitch_y = layout.model.measure.mm(14) }) catch return;
    _ = m.addStamp(.{ .panel = pi }, g, .{ .name = "Buttons", .prototype = m.protoRef(p), .w = layout.model.measure.mm(12), .h = layout.model.measure.mm(12) }) catch return;
    _ = m.fillGrid(.{ .panel = pi }, g, 0) catch return;
    // A track below: a blank after the first takes no number.
    const ri = m.addRegion(.{ .panel = pi }, "Row1", .{ .length = layout.model.measure.mm(5 * 12), .depth = layout.model.measure.mm(1 * 12), .u = layout.model.measure.mm(12), .kind = .track, .prototype = m.protoRef(p) }, .{ .x = 8, .y = 20 }) catch return;
    _ = m.insertTile(.{ .panel = pi }, ri, 0, p, 1) catch return;
    _ = m.insertTile(.{ .panel = pi }, ri, 1, m.blankPrototype() catch return, 1) catch return;
    _ = m.insertTile(.{ .panel = pi }, ri, 2, p, 1) catch return;
    _ = m.insertTile(.{ .panel = pi }, ri, 3, p, 1) catch return;
    m.syncSheets() catch {};
    doc.hist.snapshot(m) catch {};
    // The middle of the grid's second row chosen: its number shows.
    doc.state.context = .{ .panel = pi };
    for (m.panels.items[pi].content.grids.items[g].instances.items) |inst| if (inst.row == 1 and inst.col == 1) {
        doc.state.context = .{ .tile = layout.model.refId(inst.tile) };
    };
    // GRAVEN_SEQUENCE_PROTOTYPE: the prototype chosen instead (its tracks' sources).
    if (platform.env("GRAVEN_SEQUENCE_PROTOTYPE") != null) doc.state.context = .{ .prototype = p };
    doc.state.view.fit = .{ .x0 = -5, .y0 = -5, .x1 = 75, .y1 = 65 };
}

pub var sample_nameplate = false;

/// GRAVEN_SAMPLE=money: Starward Estates' credit notes (the guide's money
/// chapter): a 120 × 60 mm note with its value large in the middle over a
/// band in its colour (a colour slot, "tint"), and a note sheet of seven
/// values, each in its colour and quantity.
pub fn loadMoneySample() void {
    const style = app.labelStyle() catch return;
    app.starwardFace(style, "Medium");
    const big = app.act(.addStyle, .{ "Note value", layout.model.StyleSize{ .cap_height = 12 } }) catch return;
    app.starwardFace(big, "SemiBold");
    const white: layout.art.Color = .{ .r = 255, .g = 255, .b = 255 };
    const tint: []const layout.model.ColourSlot = &.{.{ .name = "tint", .color = .{ .r = 0x46, .g = 0x82, .b = 0xb4 } }};
    const note = app.act(.addPrototype, .{"Note", layout.model.PrototypeSpec{
        .unit = 60,
        .expand = .{ .horizontal = true, .vertical = true },
        .widths = &.{2},
        .heights = &.{1},
        .body_inset = .all(1.5),
        .face_inset = .all(4),
        .colours = tint,
        .tracks = &.{
            .{ .name = "bank", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .left = layout.model.measure.mm(4), .right = layout.model.measure.mm(4), .bottom = layout.model.measure.mm(44) } }, .colour_slot = "tint" },
            .{ .name = "value", .style = doc.state.model.refFor(layout.model.TextStyle, big), .alignment = .centre, .place = .{ .inset = .{ .left = layout.model.measure.mm(20), .right = layout.model.measure.mm(20), .top = layout.model.measure.mm(13), .bottom = layout.model.measure.mm(13) } }, .colour = white },
            .{ .name = "word", .style = doc.state.model.refFor(layout.model.TextStyle, style), .alignment = .centre, .place = .{ .inset = .{ .left = layout.model.measure.mm(4), .right = layout.model.measure.mm(4), .top = layout.model.measure.mm(44) } }, .colour_slot = "tint" },
        },
    }}) catch return;
    const spaces = doc.state.model.spaces.items.len;
    _ = app.act(.addColourArea, .{ note, "tint", layout.model.Sides{ .left = layout.model.measure.mm(16), .right = layout.model.measure.mm(16), .top = layout.model.measure.mm(15), .bottom = layout.model.measure.mm(15) } }) catch {};
    if (doc.state.model.spaces.items.len > spaces) doc.state.context = .{ .space = 0 };
    const id = sheet_view.startBuildSheet(note, 4) orelse return;
    const Col = struct {
        pub fn of(sid: layout.model.ObjectId, name: []const u8) ?usize {
            const k = doc.state.model.sheetIndex(sid) orelse return null;
            for (0..doc.state.model.sheets.items[k].gridCols()) |j| if (std.mem.eql(u8, doc.state.model.sheets.items[k].colName(j), name)) return j;
            return null;
        }
    };
    const notes = [_][4][]const u8{
        .{ "1", "ONE CREDIT", "silver", "4" },
        .{ "5", "FIVE CREDITS", "hotpink", "4" },
        .{ "10", "TEN CREDITS", "deepskyblue", "4" },
        .{ "20", "TWENTY CREDITS", "seagreen", "4" },
        .{ "50", "FIFTY CREDITS", "mediumorchid", "3" },
        .{ "100", "ONE HUNDRED CREDITS", "darkorange", "3" },
        .{ "500", "FIVE HUNDRED CREDITS", "crimson", "3" },
    };
    for (notes, 1..) |n, k| {
        var nb: [32]u8 = undefined;
        const name = std.fmt.bufPrint(&nb, "{s} cr", .{n[0]}) catch n[0];
        if (k > 1) _ = app.act(.addSheetRow, .{ id, null, name }) catch return;
        _ = app.act(.setSheetCell, .{ id, k, 0, name }) catch {};
        if (Col.of(id, "bank")) |c| _ = app.act(.setSheetCell, .{ id, k, c, "STARWARD CREDIT AUTHORITY" }) catch {};
        if (Col.of(id, "value")) |c| _ = app.act(.setSheetCell, .{ id, k, c, n[0] }) catch {};
        if (Col.of(id, "word")) |c| _ = app.act(.setSheetCell, .{ id, k, c, n[1] }) catch {};
        if (Col.of(id, "tint")) |c| _ = app.act(.setSheetCell, .{ id, k, c, n[2] }) catch {};
        if (Col.of(id, "Quantity")) |c| _ = app.act(.setSheetCell, .{ id, k, c, n[3] }) catch {};
    }
    if (app.act(.addProcess, .{layout.model.process.builtin("Generic office inkjet printer").?})) |printer| {
        if (!app.starter_unfinished) _ = app.act(.addPlan, .{manufacture.Plan{
            .name = "Print the money",
            .operations = &.{.{ .name = "Print", .process = doc.state.model.refFor(layout.model.Process, printer), .impose = .{ .sheets = &.{doc.state.model.refFor(layout.model.LegendSheet, id)}, .method = .guillotine } }},
        }}) catch {};
    } else |_| {}
    doc.state.context = .{ .sheet = id };
    doc.state.view.fit = .{ .x0 = -10, .y0 = -6 * 60 - 10, .x1 = 4 * 120 + 10, .y1 = 10 };
}

/// GRAVEN_SAMPLE=flow-turned: the free columns joined into one flow, text
/// running from the first, turned 15°, into the second and third.
pub fn loadFlowTurned() !void {
    try samples.loadColumnsSampleWith(false);
    const m = &doc.state.model;
    const p: Parent = .{ .panel = m.panels.items.len - 1 };
    try m.joinTracks(p, 0, 1);
    try m.joinTracks(p, 1, 2);
    const words = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. How vexingly quick daft zebras jump. Sphinx of black quartz, judge my vow. ";
    var buf: [words.len * 8]u8 = undefined;
    for (0..8) |k| @memcpy(buf[k * words.len ..][0..words.len], words);
    try m.insertRun(p, 0, 0, .{ .style = m.refFor(layout.model.TextStyle, try app.labelStyle()), .content = &buf });
    try doc.hist.snapshot(m);
    try app.act(.setTransform, .{ m.regionsIn(p)[0].id, .{ .rotate = layout.model.measure.deg(15) } });
}

/// `periods` periods of a sine wave `len` mm long, `amp` mm high either
/// side of y = 0, from x = 0, as cubic Béziers: `per` to a period, each
/// the Hermite cubic matching the sine and its slope at both ends (4 to a
/// period: within about 1 % of the amplitude; 8: under 0.1 %).
pub fn sineCubics(a: std.mem.Allocator, len: f64, amp: f64, periods: u32, per: u32) ![]geom.Segment {
    const n = periods * per;
    const out = try a.alloc(geom.Segment, n);
    const k = 2.0 * std.math.pi * @as(f64, @floatFromInt(periods)) / len;
    const h = len / @as(f64, @floatFromInt(n));
    for (out, 0..) |*sg, i| {
        const x0 = h * @as(f64, @floatFromInt(i));
        const x1 = x0 + h;
        const y0 = amp * @sin(k * x0);
        const y1 = amp * @sin(k * x1);
        const d0 = amp * k * @cos(k * x0);
        const d1 = amp * k * @cos(k * x1);
        sg.* = .{ .cubic = .{
            .{ .x = x0, .y = y0 },
            .{ .x = x0 + h / 3, .y = y0 + d0 * h / 3 },
            .{ .x = x1 - h / 3, .y = y1 - d1 * h / 3 },
            .{ .x = x1, .y = y1 },
        } };
    }
    return out;
}

/// GRAVEN_SAMPLE=unhandled: the Eurorack example with two objects of
/// kinds this Graven does not know, as a newer Graven would have saved
/// them: a "hologram" with an outline and a cached drawing, moved 5 mm
/// since by an older version, and a "sound-zone" with a bounding box only, and a "laser-guide" line without end
/// (docs/data-model.md, Compatibility).
pub fn addUnhandledObjects() void {
    const m = &doc.state.model;
    const ci = m.canvasIndex() orelse return;
    const sp = m.spaces.items[ci];
    const base = sp.layers.items[sp.layerIndex(.none) orelse return].id;
    const al = m.arena.allocator();
    const add = struct {
        fn f(mm: *layout.model.Model, a: std.mem.Allocator, layer: layout.model.CoreId, fb: layout.model.Fallback) !void {
            const id: layout.model.CoreId = .fresh();
            try mm.logic.s.add(a, layer, @intCast(mm.logic.s.membersOf(layer).?.len()), id, .unhandled);
            try mm.logic.fallback.put(a, id, fb);
        }
    }.f;
    var hex: [6]geom.Point = undefined;
    for (&hex, 0..) |*p, k| {
        const t = std.math.pi / 3.0 * @as(f64, @floatFromInt(k));
        p.* = .{ .x = 55 + 14 * @cos(t), .y = 90 + 14 * @sin(t) };
    }
    const drawn = [_]layout.model.DrawnPath{
        .{ .pieces = &.{.{ .arc = .{ .centre = .{ .x = 55, .y = 90 }, .r = 8, .a0 = 0, .a1 = 2 * std.math.pi } }}, .closed = true, .stroke = .{ .rgba = 0x3070c0ff, .width = 0.5 } },
        .{ .pieces = &.{.{ .cubic = .{ .{ .x = 45, .y = 90 }, .{ .x = 50, .y = 100 }, .{ .x = 60, .y = 80 }, .{ .x = 65, .y = 90 } } }}, .stroke = .{ .rgba = 0x3070c0ff, .width = 0.5 } },
    };
    add(m, al, base, .{ .name = "hologram", .extent = .of(.{ .x0 = 41, .y0 = 76, .x1 = 69, .y1 = 104 }), .outline = al.dupe(geom.Point, &hex) catch return, .drawn = al.dupe(layout.model.DrawnPath, &drawn) catch return, .drawn_hash = 1, .moved = .{ .x = .ofMm(5) } }) catch return;
    add(m, al, base, .{ .name = "sound-zone", .extent = .of(.{ .x0 = 40, .y0 = 20, .x1 = 80, .y1 = 50 }) }) catch return;
    add(m, al, base, .{ .name = "laser-guide", .unbounded = al.dupe(layout.model.Ray, &.{.{ .at = .{ .x = 40, .y = 0 }, .dir = .{ .x = 1, .y = 1 } }}) catch return }) catch return;
    // A second layer to move them to; then as if opened from a file (undo
    // goes back to here).
    _ = m.addLayer(ci, "Annotations") catch return;
    doc.hist.reset(m) catch {};
}

/// GRAVEN_SAMPLE=following: a panel made from a sketch's rectangle, on the
/// canvas, in 3D beside it, and the sketch open beside both: drag a corner
/// and the others follow (`following`).
pub fn loadFollowingSample() void {
    const sk = app.act(.newSketch, .{}) catch return;
    const corners = [_]geom.Point{ .{ .x = -25, .y = -20 }, .{ .x = 25, .y = -20 }, .{ .x = 25, .y = 20 }, .{ .x = -25, .y = 20 } };
    var side: [corners.len]u32 = undefined;
    for (&side, 0..) |*g, i| g.* = app.act(.editSketch, .{ sk, layout.model.SketchEdit{ .segment = .{ .a = corners[i], .b = corners[(i + 1) % side.len] } } }) catch return;
    for (side, 0..) |g, i| _ = app.act(.editSketch, .{ sk, layout.model.SketchEdit{ .constrain = .{ .kind = .{ .coincident = .{ .{ .geom = g, .role = .end }, .{ .geom = side[(i + 1) % side.len], .role = .start } } } } } }) catch return;
    _ = app.act(.editSketch, .{ sk, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 8 } } }) catch return;
    for (side) |g| _ = app.act(.setInk, .{ sk, g, true }) catch {};
    _ = app.act(.insertSketchPanel, .{ doc.shown_space, sk, geom.Point{ .x = 0, .y = 0 } }) catch return;
    app.splitView(.across);
    app.vl.views[app.vl.active].solid = true;
    app.splitView(.across);
    app.vl.views[app.vl.active].solid = false;
    sketch_session.openHome(doc.state.model.homeOf(doc.state.model.sketches.items[sk].id) orelse return);
}
