const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const prompts = @import("../prompts.zig");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const glyphic = @import("graven_glyphic");
const text_sample = @import("../text_sample.zig");
const desktop = @import("../desktop.zig");
const ghost_pane = @import("../ghost.zig");
const settings_file = @import("../settings.zig");
const history = layout.history;
const locale = @import("../locale.zig");
const fontwin = @import("../fontwin.zig");
const inspector = @import("../inspector.zig");
const treerow = @import("../treerow.zig");
const folders = @import("graven_fonts_folders");
const editor_fonts = @import("graven_editor_fonts");
const richtext = @import("graven_richtext");
const icons = @import("../icons.zig");
const ext_icon = @import("../ext_icon.zig");
const settings_view = @import("../settings/root.zig");
const menus = @import("../menus.zig");
const maturity = @import("../maturity.zig");
const wasm_widgets = @import("../wasm_widgets.zig");
const iconfile = @import("../iconfile.zig");
const motd = @import("../motd.zig");
const use_cases = @import("../use_cases.zig");
const guides = @import("../guide.zig");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const screen_profile = @import("../screen_profile.zig");
const canvas_theme = @import("theme.zig");
const chrome = @import("../chrome.zig");
const construction_style = @import("construction.zig");
const spark = @import("../cursor.zig");
const layouts = @import("../layouts.zig");
const docviews = @import("graven_ui").views;
const section3d = @import("../section3d.zig");
const ao3d = @import("../ao.zig");
const keymap = @import("../keymap.zig");
const digraphs = @import("../digraphs.zig");
const bg_grid = @import("../grid.zig");
const glyphs = @import("../glyphs.zig");
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const messages = @import("../messages.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const cut_view = @import("../view3d/cut_view.zig");
const draw3d = @import("../view3d/draw3d.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const project_tool = @import("../view3d/project_tool.zig");
const faces3d = @import("../view3d/faces.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const shade3d = @import("../view3d/shade3d.zig");
const samples = @import("../samples.zig");
const test_api = @import("../test_api.zig");
const gen_objects = @import("../gen_objects.zig");
const sheet_view = @import("../sheet/root.zig");
const manufacture_view = @import("../manufacture_view.zig");
const eq_edit = @import("../eq_edit.zig");
const style_props = @import("../style_props.zig");
const browser_pane = @import("../browser_pane.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const canvas_dims = @import("dims.zig");
const canvas_grids = @import("grids.zig");
const canvas_pointer = @import("pointer.zig");
const canvas_select = @import("select.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_session = @import("../sketch/session.zig");
const sketch_ribbon = @import("../sketch/ribbon.zig");
const sketch_draw = @import("../sketch/draw.zig");
const sketch_tools = @import("../sketch/tools.zig");
const part_design = @import("../view3d/part_design.zig");
const refs3d = @import("../refs3d.zig");
const figure_props = @import("../figure_props.zig");
const tile_sketch = @import("../tile_sketch.zig");
const sketch_pick = @import("../sketch/pick.zig");
const sketch_place = @import("../sketch/place.zig");
const sketch_constrain = @import("../sketch/constrain.zig");
const sketch_select = @import("../sketch/select.zig");
const sketch_ink = @import("../sketch/ink.zig");
const sketch_paths = @import("../sketch/paths.zig");
const sketch_captions = @import("../sketch/captions.zig");
const sketch_events = @import("../sketch/events.zig");
const sketch_properties = @import("../sketch/properties.zig");
const sketch_external = @import("../sketch/external.zig");
const sketch_on_canvas = @import("../sketch/on_canvas.zig");
const testing_api = test_api.testing_api;
const geom = layout.geom;
const Boundary = geom.path.Path;
const Model = layout.Model;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const main = dvui.App.main;
const panic = dvui.App.panic;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const process = layout.model.process;
const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const Feature = layout.model.Feature;
const strokefont = geom.strokefont;
const SkTool = @import("../sketch/tools.zig").SkTool;
const canvas_layers = @import("layers.zig");
const canvas_events = @import("events.zig");
const app = @import("../main.zig");
const files = @import("../files.zig");
const sheet_edit = @import("../sheet/edit.zig");
const canvas_colours = @import("colours.zig");
const image_format = layout.format_image;
const canvas_panels = @import("panels.zig");
const canvas_transform = @import("transform.zig");
const canvas_paint = @import("paint.zig");
const canvas_insets = @import("insets.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");

/// An image's properties: its layer, place, physical size, pixels and
/// effective resolution.
pub fn imageProperties(space: usize, index: usize) !void {
    const saved_group = app.pushGroup("image");
    defer app.popGroup(saved_group);
    const im = imageAt(space, index) orelse return;
    app.propText("Name", "{s}", .{doc.state.model.nameOf(im)}, 1);
    if (canvas_layers.layerChoice(space, doc.state.model.layerOf(space, im.id), 2)) |l| try app.act(.setImage, .{ space, index, doc.state.model.posOf(im), layout.model.measure.mmOf(im.w), l });
    app.propText("Place", "({d:.1}, {d:.1}) mm", .{ doc.state.model.posOf(im).x, doc.state.model.posOf(im).y }, 3);
    var buf: [32]u8 = undefined;
    if (app.sizesProp("Width, mm", std.fmt.bufPrint(&buf, "{d:.2}", .{layout.model.measure.mmOf(im.w)}) catch "", 4)) |list| if (list.len == 1) {
        app.act(.setImage, .{ space, index, doc.state.model.posOf(im), list[0], doc.state.model.layerOf(space, im.id) }) catch {
            app.tell("A width must be more than 0. ");
        };
    };
    app.propText("Height", "{d:.2} mm (keeps its proportions)", .{layout.model.measure.mmOf(im.h)}, 5);
    app.propText("Resolution", "{d:.0} dpi at this size", .{im.dpi()}, 7);
    app.propText("Moves", "{s}", .{"arrow keys, 1 mm"}, 8);
    if (doc.state.model.spaces.items[space].layerIndex(doc.state.model.layerOf(space, im.id))) |li| canvas_layers.layerFlags(space, li, 9);
    canvas_transform.objectProps(im.id, 9800);
    app.keyButton(@src(), "remove-image", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    fileProperties(im.data, im.format, 100);
}

/// What image file `data` (in `format`) says of itself, read from its
/// headers (`graven_format_image`): what every image has, then what its
/// format embeds (text, camera data, comments …), each under a heading.
pub fn fileProperties(data: []const u8, format: layout.model.ImageFormat, n: usize) void {
    if (data.len == 0) {
        app.propText("Image file", "{s}", .{"linked, not read"}, n);
        return;
    }
    const props = image_format.properties(dvui.currentWindow().arena(), data, format) catch return;
    {
        const saved_group = app.pushGroup("image-info");
        defer app.popGroup(saved_group);
        app.heading("{s}", .{"Image file"}, n);
        for (props.common, 0..) |p, k| app.propText(p.key, "{s}", .{p.value}, n + 1 + k);
    }
    if (props.embedded.len == 0) return;
    app.heading("{s}", .{"Embedded in it"}, n + 50);
    // Names a file chose (its text chunks' keywords): plain rows, not
    // elements of the registry.
    for (props.embedded, 0..) |p, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 51 + k });
        defer row.deinit();
        dvui.labelNoFmt(@src(), p.key, .{}, app.propLabelOpts());
        dvui.labelNoFmt(@src(), p.value, .{}, app.propValueOpts());
    }
}

/// Moves the selected image 1 mm the way an arrow points.
pub fn moveImageKey(code: dvui.enums.Key) bool {
    const c = switch (doc.state.context) {
        .image => |c| c,
        else => return false,
    };
    const im = imageAt(c.space, c.index) orelse return false;
    const d: geom.Point = switch (code) {
        .up => .{ .x = 0, .y = canvas_events.nudge_mm },
        .down => .{ .x = 0, .y = -canvas_events.nudge_mm },
        .left => .{ .x = -canvas_events.nudge_mm, .y = 0 },
        .right => .{ .x = canvas_events.nudge_mm, .y = 0 },
        else => return false,
    };
    app.actM(app.mergeKey(.{ "moveImageKey", doc.state.context }), .setImage, .{ c.space, c.index, .{ .x = doc.state.model.posOf(im).x + d.x, .y = doc.state.model.posOf(im).y + d.y }, layout.model.measure.mmOf(im.w), doc.state.model.layerOf(c.space, im.id) }) catch return false;
    return true;
}

/// Linked images that could not be used on opening (missing, or changed
/// since they were linked), shown until answered. Owned.
pub var image_problems: std.ArrayList(ImageProblem) = .empty;

const ImageProblem = struct { kind: @FieldType(layout.linked.Problem, "kind"), id: layout.model.ObjectId, name: []u8, path: []u8, state: layout.linked.State, now: [64]u8, part_dir: []u8 };

pub fn clearImageProblems() void {
    dropProblems(doc.state.gpa, &image_problems);
}

pub const Problems = std.ArrayList(ImageProblem);

/// `found` (`layout.linked.load`'s, in a document in folder `dir`), held
/// until they are shown. On any thread.
pub fn problemsOf(gpa: std.mem.Allocator, found: []const layout.linked.Problem, dir: []const u8) Problems {
    var out: Problems = .empty;
    for (found) |p| out.append(gpa, .{
        .kind = p.kind,
        .id = p.id,
        .name = gpa.dupe(u8, p.name) catch continue,
        .path = gpa.dupe(u8, p.path) catch continue,
        .state = p.state,
        .now = p.now,
        .part_dir = gpa.dupe(u8, dir) catch continue,
    }) catch {};
    return out;
}

pub fn dropProblems(gpa: std.mem.Allocator, list: *Problems) void {
    for (list.items) |p| {
        gpa.free(p.name);
        gpa.free(p.path);
        gpa.free(p.part_dir);
    }
    list.deinit(gpa);
    list.* = .empty;
}

/// Those of the document opened now, shown until answered (taken from
/// `list`).
pub fn noteProblems(list: *Problems) void {
    const n = list.items.len;
    dropProblems(doc.state.gpa, &image_problems);
    image_problems = list.*;
    list.* = .empty;
    if (n > 0) app.sayFmt(.warning, "{d} linked image{s} could not be used: missing, or changed since linked. ", .{ n, if (n == 1) "" else "s" });
}

/// The notice for linked images that could not be used: which, and why.
/// Changed files are taken as they are now only when the user says so.
pub fn imageProblemsPrompt() void {
    const a = dvui.currentWindow().arena();
    const n = image_problems.items.len;
    var changed = false;
    var list: std.ArrayList([]const u8) = .empty;
    for (image_problems.items, 0..) |p, k| {
        if (p.state == .changed) changed = true;
        if (k < 8) list.append(a, std.fmt.allocPrint(a, "{s}  ({s}): {s}", .{ p.name, p.path, switch (p.state) {
            .changed => "changed since it was linked, not used",
            .missing => "missing, not shown or made",
            .ok => "",
        } }) catch p.name) catch {};
    }
    if (n > 8) list.append(a, std.fmt.allocPrint(a, "and {d} more", .{n - 8}) catch "and more") catch {};
    prompts.question(@src(), .{
        .group = "dialog.linked-images",
        .title = std.fmt.allocPrint(a, "{d} linked image{s} not used", .{ n, if (n == 1) "" else "s" }) catch "Linked images not used",
        .says = &.{if (changed) "A file was changed or replaced on disk since it was linked, or is missing:" else "These files are missing:"},
        .list = list.items,
        .buttons = if (changed) &.{ "use-the-files-as-they-are-now", "ok" } else &.{"ok"},
        .enter = "ok",
        .escape = "ok",
        .w = 700,
        .overlay = 17,
    });
}

/// The changed linked images taken as their files are now: read again,
/// their hashes renewed (a step), the project's files too.
pub fn acceptChangedImages() void {
    var w: Changed = .{ .arena = .init(doc.state.gpa) };
    const a = w.arena.allocator();
    var first: []const u8 = "";
    for (image_problems.items) |p| {
        if (p.state != .changed) continue;
        const full = layout.linked.resolve(a, p.part_dir, p.path) catch continue;
        const path = a.dupe(u8, p.path) catch continue;
        w.images.append(a, .{ .kind = p.kind, .id = p.id, .path = path, .full = full }) catch continue;
        if (first.len == 0) first = p.name;
    }
    files.read(Changed, first, w);
    clearImageProblems();
}

const Changed = struct {
    arena: std.heap.ArenaAllocator,
    images: std.ArrayList(struct { kind: @FieldType(layout.linked.Problem, "kind"), id: layout.model.ObjectId, path: []const u8, full: []const u8, sha256: ?[64]u8 = null }) = .empty,

    pub const Got = void;

    pub fn read(w: *Changed, j: *files.Job) !void {
        for (w.images.items) |*im| {
            const bytes = j.bytesOf(im.full, 256 << 20) catch |err| switch (err) {
                error.Canceled, error.OutOfMemory => return err,
                else => continue,
            };
            im.sha256 = layout.linked.put(bytes);
        }
    }

    pub fn give(w: *Changed, _: *files.Job, _: void) void {
        var unread: usize = 0;
        for (w.images.items) |*im| {
            const sha: []const u8 = if (im.sha256) |*s| s else {
                unread += 1;
                continue;
            };
            switch (im.kind) {
                .image_file => app.act(.linkImageFile, .{ im.id, im.path, sha }) catch continue,
                .reference => for (doc.state.model.spaces.items, 0..) |sp, si| {
                    for (sp.images.items) |x| if (x.id == im.id) {
                        app.act(.linkImage, .{ si, im.id, im.path, sha }) catch {};
                        break;
                    };
                },
            }
        }
        if (unread > 0) return app.sayFmt(.warning, "{d} of the changed images could not be read. ", .{unread});
        app.tell("The changed images are used as their files are now (unsaved). ");
    }

    pub fn deinit(w: *Changed) void {
        w.arena.deinit();
    }
};

/// What an image kept in the document is for, once it is.
pub const For = union(enum) {
    /// Chosen in the Browser.
    browser,
    /// This fill style paints with it.
    fill: layout.model.ObjectId,
    /// This cell names it.
    cell: sheet_edit.NamingCell,
};

/// Reads image file `path` into the document's images (Browser, Images):
/// what image fills paint with.
pub fn importImage(path: []const u8, what: For) void {
    files.read(Keep, path, .{ .what = what });
}

/// As `importImage`, here and now, for samples: its index, or null (said
/// why).
pub fn importImageNow(path: []const u8) ?usize {
    const n = doc.state.model.image_files.items.len;
    const chosen = doc.state.context;
    defer doc.state.context = chosen;
    importImage(path, .browser);
    files.finish();
    return if (doc.state.model.image_files.items.len > n) n else null;
}

/// An image file read: its bytes as they are.
const Picture = struct { bytes: []const u8, w: u32, h: u32, tint: ?layout.art.Color = null };

const not_image = "That is not an image Graven reads (" ++ layout.model.ImageFormat.names ++ "). ";

const Keep = struct {
    what: For,

    pub const Got = Picture;

    pub fn read(_: *Keep, j: *files.Job) !Picture {
        const bytes = try j.bytes(256 << 20);
        try j.t.at("decoding an image");
        var pw: c_int = 0;
        var ph: c_int = 0;
        var channels: c_int = 0;
        const px = dvui.c.stbi_load_from_memory(bytes.ptr, @intCast(bytes.len), &pw, &ph, &channels, 4);
        if (px == null or pw <= 0 or ph <= 0) return j.refuse(not_image);
        defer dvui.c.stbi_image_free(px);
        // Its mean colour, standing for it where one colour must.
        const n = @as(usize, @intCast(pw)) * @as(usize, @intCast(ph));
        var sum: [3]u64 = .{ 0, 0, 0 };
        const step = @max(1, n / 65536);
        var seen: u64 = 0;
        var i: usize = 0;
        while (i < n) : (i += step) {
            for (0..3) |ch| sum[ch] += px[4 * i + ch];
            seen += 1;
        }
        return .{ .bytes = bytes, .w = @intCast(pw), .h = @intCast(ph), .tint = .{ .r = @intCast(sum[0] / seen), .g = @intCast(sum[1] / seen), .b = @intCast(sum[2] / seen) } };
    }

    pub fn give(w: *Keep, j: *files.Job, p: Picture) void {
        const m = &doc.state.model;
        const ii = app.act(.addImageFile, .{ j.stem(), p.bytes, formatOf(p.bytes), p.w, p.h, p.tint.?, j.base() }) catch return app.tell("The image could not be kept. ");
        app.tell("Image kept in the document: choose it in an image fill. ");
        switch (w.what) {
            .browser => doc.state.context = .{ .image_file = ii },
            .fill => |id| {
                var st = m.fill_styles.items[m.fillStyleIndex(id) orelse return].*;
                const image = m.refFor(layout.model.ImageFile, m.image_files.items[ii].id);
                // (Painted with an image already, it keeps how that was placed.)
                if (st.pattern == .image) st.pattern.image.image = image else st.pattern = .{ .image = .{ .image = image } };
                _ = app.act(.setFillStyle, .{ id, st }) catch {};
            },
            .cell => |c| c.name(j.path, m.image_files.items[ii].name),
        }
    }
};

/// Space `space`'s References layer (output none: shown, never made),
/// made at the top of its stack if it has none.
fn referenceLayer(space: usize) ?layout.model.ObjectId {
    if (space >= doc.state.model.spaces.items.len) return null;
    for (doc.state.model.spaces.items[space].layers.items, 0..) |l, li| {
        if (std.mem.eql(u8, doc.state.model.nameOf(l), "References") and doc.state.model.layerLook(space, li).output == .none) return l.id;
    }
    const li = app.act(.addLayer, .{ space, @as([]const u8, "References") }) catch return null;
    var look = doc.state.model.layerLook(space, li);
    look.output = .none;
    app.act(.setLayer, .{ space, li, @as([]const u8, "References"), look }) catch return null;
    return doc.state.model.spaces.items[space].layers.items[li].id;
}

/// Reads image file `path` and places it in the shown space, as a
/// reference image, in the middle of the view.
pub fn placeImage(path: []const u8) void {
    files.read(Place, path, .{ .space = app.spaceId(doc.shown_space), .at = .{ .x = doc.state.view.cx, .y = doc.state.view.cy } });
}

const Place = struct {
    space: layout.model.ObjectId,
    at: geom.Point,

    pub const Got = Picture;

    pub fn read(_: *Place, j: *files.Job) !Picture {
        const bytes = try j.bytes(256 << 20);
        var pw: c_int = 0;
        var ph: c_int = 0;
        var channels: c_int = 0;
        if (dvui.c.stbi_info_from_memory(bytes.ptr, @intCast(bytes.len), &pw, &ph, &channels) == 0 or pw <= 0 or ph <= 0) return j.refuse(not_image);
        return .{ .bytes = bytes, .w = @intCast(pw), .h = @intCast(ph) };
    }

    pub fn give(p: *Place, j: *files.Job, im: Picture) void {
        const space = doc.state.model.spaceIndex(p.space) orelse return app.tell("The canvas the image was for has been removed. ");
        // At 150 dpi.
        const w = @as(f64, @floatFromInt(im.w)) / 150.0 * 25.4;
        const hgt = w * @as(f64, @floatFromInt(im.h)) / @as(f64, @floatFromInt(im.w));
        const box: geom.Box = .{ .x0 = p.at.x - w / 2, .y0 = p.at.y - hgt / 2, .x1 = p.at.x + w / 2, .y1 = p.at.y + hgt / 2 };
        // A placed image is a reference to trace over (the owner, 2026-12-02):
        // on the space's References layer, which is shown but never made.
        // Images that are made go through image fills.
        const layer = referenceLayer(space) orelse return app.tell("The References layer could not be made. ");
        const ii = app.act(.addImage, .{ space, j.base(), im.bytes, formatOf(im.bytes), im.w, im.h, box, layer }) catch return app.tell("The image could not be placed. ");
        doc.state.context = .{ .image = .{ .space = space, .index = ii } };
        app.tell("A reference image, at 150 dpi, on the References layer (never made): set its width in its properties. ");
    }
};

/// The format of bytes the decoder has read: by their signature, else
/// TGA (which has none).
fn formatOf(bytes: []const u8) layout.model.ImageFormat {
    return layout.model.ImageFormat.sniff(bytes) orelse .tga;
}

pub fn imageAt(space: usize, index: usize) ?layout.model.Image {
    if (space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[space].images.items;
    return if (index < list.len) list[index].* else null;
}

/// The images of space `space` on layer `layer`, at their physical size,
/// blended as the layer says.
pub fn drawImages(area: dvui.Rect.Physical, space: usize, layer: layout.model.ObjectId, blend: layout.model.Blend) void {
    const sp = doc.state.model.spaces.items[space].*;
    const px = dvui.windowNaturalScale();
    for (sp.images.items, 0..) |im, ii| {
        if ((if (doc.state.model.layerOf(space, im.id) == .none) sp.baseLayer() else doc.state.model.layerOf(space, im.id)) != layer) continue;
        const own = im.box(.{ .x = 0, .y = 0 });
        const map = doc.state.model.shownMap(im.id) orelse continue;
        const r = doc.state.view.rect(area, layout.model.mappedBox(own, map));
        const src: dvui.ImageSource = .{ .imageFile = .{ .bytes = im.data, .name = doc.state.model.nameOf(im) } };
        const tex = src.getTexture() catch {
            r.stroke(.square, .{ .thickness = px, .color = .{ .color = canvas_colours.now.problem } });
            continue;
        };
        if (dvui.backend.kind == .sdl3) _ = dvui.backend.c.SDL_SetTextureBlendMode(@ptrCast(@alignCast(tex.ptr)), canvas_layers.sdlBlend(blend));
        // The layer's opacity in the image's own colour: drawing may be
        // replayed after the current alpha is back to 1.
        const a = dvui.currentWindow().alpha;
        dvui.alphaSet(1);
        // The display's white level dims it; its gamma cannot reach pixels.
        if (canvas_select.moves(map)) {
            dvui.renderTexture(tex, .{ .r = r, .s = px }, .{ .colormod = app.pictureColor().opacity(a) }) catch {};
        } else turned(area, tex, own, map, app.pictureColor().opacity(a));
        dvui.alphaSet(a);
        const sel = switch (doc.state.context) {
            .image => |c| c.space == space and c.index == ii,
            else => false,
        };
        if (sel) canvas_tracks.marchingMapped(area, own, map, canvas_colours.now.selected, 2 * px);
    }
}

/// An image turned, skewed or mirrored: its rectangle `b` as `map` puts it.
fn turned(area: dvui.Rect.Physical, tex: dvui.Texture, b: geom.Box, map: geom.Affine, colour: dvui.Color) void {
    const lifo = dvui.currentWindow().lifo();
    var tb = dvui.Triangles.Builder.init(lifo, 4, 6) catch return;
    defer tb.deinit(lifo);
    const q = canvas_tracks.mappedBoxPx(area, map, b);
    const uv = [4][2]f32{ .{ 0, 1 }, .{ 1, 1 }, .{ 1, 0 }, .{ 0, 0 } };
    for (q[0..4], uv) |p, u| tb.appendVertex(.{ .pos = p, .col = .fromColor(colour), .uv = u });
    tb.appendTriangles(&canvas_paint.ccw(q[0], q[1], q[2], 0, 1, 2));
    tb.appendTriangles(&canvas_paint.ccw(q[0], q[2], q[3], 0, 2, 3));
    dvui.renderTriangles(tb.build_unowned(), tex) catch {};
}

/// The top-most image of the shown space under `at` on an open layer.
pub fn imageUnder(at: geom.Point) ?app.Context {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const sp = doc.state.model.spaces.items[doc.shown_space].*;
    var hit: ?app.Context = null;
    var hit_layer: usize = 0;
    for (sp.images.items, 0..) |im, ii| {
        if (!canvas_select.holds(im.id, im.box(.{ .x = 0, .y = 0 }), at) or !canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, im.id))) continue;
        const li = sp.layerIndex(doc.state.model.layerOf(doc.shown_space, im.id)) orelse 0;
        if (hit == null or li >= hit_layer) {
            hit = .{ .image = .{ .space = doc.shown_space, .index = ii } };
            hit_layer = li;
        }
    }
    return hit;
}
