const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const glyphic = @import("graven_glyphic");
const text_sample = @import("../text_sample.zig");
const desktop = @import("../desktop.zig");
const ghost_pane = @import("../ghost.zig");
const settings_file = @import("../settings.zig");
const graven_project = @import("graven_project");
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
const links = @import("../links.zig");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const screen_profile = @import("../screen_profile.zig");
const canvas_theme = @import("theme.zig");
const chrome = @import("../chrome.zig");
const construction_style = @import("construction.zig");
const spark = @import("../cursor.zig");
const layouts = @import("../layouts.zig");
const docviews = @import("../views.zig");
const section3d = @import("../section3d.zig");
const ao3d = @import("../ao.zig");
const keymap = @import("../keymap.zig");
const digraphs = @import("../digraphs.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const bg_grid = @import("../grid.zig");
const reflow = @import("../reflow.zig");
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
const sketch_make = @import("../sketch/make.zig");
const sketch_constrain = @import("../sketch/constrain.zig");
const sketch_select = @import("../sketch/select.zig");
const sketch_drag = @import("../sketch/drag.zig");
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
    if (canvas_layers.layerChoice(space, doc.state.model.layerOf(space, im.uid), 2)) |l| try app.act(.setImage, .{ space, index, doc.state.model.posOf(im), im.w, l });
    app.propText("Place", "({d:.1}, {d:.1}) mm", .{ doc.state.model.posOf(im).x, doc.state.model.posOf(im).y }, 3);
    var buf: [32]u8 = undefined;
    if (app.sizesProp("Width, mm", std.fmt.bufPrint(&buf, "{d:.2}", .{im.w}) catch "", 4)) |list| if (list.len == 1) {
        app.act(.setImage, .{ space, index, doc.state.model.posOf(im), list[0], doc.state.model.layerOf(space, im.uid) }) catch {
            app.tell("A width must be more than 0. ");
        };
    };
    app.propText("Height", "{d:.2} mm (keeps its proportions)", .{im.h}, 5);
    app.propText("Resolution", "{d:.0} dpi at this size", .{im.dpi()}, 7);
    app.propText("Moves", "{s}", .{"arrow keys, 1 mm"}, 8);
    if (doc.state.model.spaces.items[space].layerIndex(doc.state.model.layerOf(space, im.uid))) |li| canvas_layers.layerFlags(space, li, 9);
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
        dvui.labelNoFmt(@src(), p.key, .{}, .{ .min_size_content = .{ .w = app.label_width }, .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
        dvui.labelNoFmt(@src(), p.value, .{}, .{ .expand = .horizontal });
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
    app.actM(app.mergeKey(.{ "moveImageKey", doc.state.context }), .setImage, .{ c.space, c.index, .{ .x = doc.state.model.posOf(im).x + d.x, .y = doc.state.model.posOf(im).y + d.y }, im.w, doc.state.model.layerOf(c.space, im.uid) }) catch return false;
    return true;
}

/// File › Place image is asking for the file.
pub var image_prompt = false;

/// Whether the image prompt is the system's file dialog (see `askForFile`).
pub var image_prompt_system = false;

/// The prompt has just opened: its file field takes the keyboard.
pub var image_prompt_new = false;

/// The Place image prompt: an image file (`ImageFormat`), placed in the shown space
/// at 150 dpi on the active layer.
pub fn imagePrompt() void {
    if (image_prompt_system) {
        if (image_prompt_new) {
            image_prompt_new = false;
            app.system_dialog_wait = 3;
        }
        if (app.system_dialog_wait > 0) {
            app.system_dialog_wait -= 1;
            dvui.refresh(null, @src(), null);
            return;
        }
        image_prompt_system = false;
        image_prompt = false;
        dvui.refresh(null, @src(), null);
        if (dvui.dialogNativeFileOpen(dvui.currentWindow().arena(), .{ .title = "Place a reference image", .filters = &layout.model.ImageFormat.patterns, .filter_description = "Images (" ++ layout.model.ImageFormat.names ++ ")" }) catch null) |path| placeImage(path);
        return;
    }
    const saved_group = app.pushGroup("dialog.image");
    defer app.popGroup(saved_group);
    const c = app.region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 460;
    const h: f32 = 185;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none }, app.overlayOptions(11));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), "Place reference image", .{}, .{ .font = dvui.Font.theme(.heading) });
    var go = false;
    var cancel = false;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => go = true,
            kact("dialog.cancel") => cancel = true,
            else => continue,
        }
        e.handle(@src(), fw.data());
    }
    var path: []const u8 = "";
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        defer row.deinit();
        app.propName("File");
        var te = dvui.textEntry(@src(), .{}, .{ .expand = .horizontal });
        defer te.deinit();
        if (image_prompt_new) {
            // The prompt's window takes the keys, so Enter and Esc reach it.
            dvui.focusSubwindow(fw.data().id, null);
            dvui.focusWidget(te.data().id, fw.data().id, null);
            image_prompt_new = false;
        }
        if (te.enter_pressed) go = true;
        path = dvui.currentWindow().arena().dupe(u8, std.mem.trim(u8, te.textGet(), " ")) catch "";
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 8 } });
        defer row.deinit();
        app.keyButton(@src(), "cancel", 0, .{});
        app.keyButton(@src(), "place", 0, .{});
        // Its buttons as Enter and Esc: the answer pressed.
        if (app.dialogAnswered(kact("dialog.confirm"))) go = true;
        if (app.dialogAnswered(kact("dialog.cancel"))) cancel = true;
    }
    if (cancel) {
        image_prompt = false;
        dvui.refresh(null, @src(), null);
        return;
    }
    if (!go or path.len == 0) return;
    image_prompt = false;
    placeImage(path);
}

/// Asks for an image file (the system's dialog) and keeps it in the
/// document; its index among the document's images.
pub fn pickImageFile() ?usize {
    const path = (dvui.dialogNativeFileOpen(dvui.currentWindow().arena(), .{ .title = "Import an image", .filters = &layout.model.ImageFormat.patterns, .filter_description = "Images (" ++ layout.model.ImageFormat.names ++ ")" }) catch null) orelse return null;
    return importImageFile(path);
}

/// Linked images (the owner, 2026-12-04): a part in a project with a folder
/// links its images, by path and SHA-256; a part in no project keeps them.
/// For image file `path` (its `bytes`): where it is linked from, relative
/// to the part's folder, and its hash; a file outside the project's folder
/// is copied into its images/ folder first and listed in the project's
/// files. Null: not in a project, so kept in the part.
fn linkTarget(path: []const u8, bytes: []const u8) ?struct { path: []const u8, sha256: [64]u8 } {
    const dir = app.project_dir orelse return null;
    const a = dvui.currentWindow().arena();
    const base_dir = partDir() orelse dir;
    const abs = platform.absolutePath(dvui.io, a, path) orelse path;
    const inside = std.mem.startsWith(u8, abs, dir) and abs.len > dir.len and (abs[dir.len] == '/' or abs[dir.len] == '\\');
    var full: []const u8 = abs;
    if (!inside) {
        const images = std.fs.path.join(a, &.{ dir, "images" }) catch return null;
        const w = layout.linked.writeOne(a, dvui.io, images, images, std.fs.path.basename(path), bytes) catch {
            app.tell("The image could not be copied into the project's images folder. ");
            return null;
        };
        full = std.fs.path.join(a, &.{ images, w.path }) catch return null;
    }
    const sha = layout.linked.put(bytes);
    const rel = layout.linked.relative(a, base_dir, full) catch return null;
    noteProjectImage(full, &sha);
    return .{ .path = rel, .sha256 = sha };
}

/// The folder the open part's file is in (its links are relative to it).
pub fn partDir() ?[]const u8 {
    const fp = doc.file_path orelse return null;
    const a = dvui.currentWindow().arena();
    const abs = platform.absolutePath(dvui.io, a, fp) orelse fp;
    return std.fs.path.dirname(abs);
}

/// Lists image `full` in the project's files (role image, hash pinned),
/// unless it is there already.
fn noteProjectImage(full: []const u8, sha256: []const u8) void {
    if (!app.project_open) return;
    const a = dvui.currentWindow().arena();
    const rel = app.projectRelative(a, full);
    for (app.project.files.items) |*f| if (std.mem.eql(u8, f.path, rel)) {
        f.sha256 = app.project.own(sha256) catch f.sha256;
        if (app.project_dir != null) _ = app.writeProjectFile();
        return;
    };
    var kb: [64]u8 = undefined;
    const key = app.project.own(graven_project.keyFrom(&kb, std.fs.path.stem(full))) catch return;
    app.project.files.append(app.project.arena.allocator(), .{ .key = key, .path = app.project.own(rel) catch return, .role = .image, .sha256 = app.project.own(sha256) catch "" }) catch return;
    if (app.project_dir != null) _ = app.writeProjectFile();
}

/// The open part's embedded images written into `<project>/images/` and
/// linked from there, relative to `base_dir` (the part's folder): a part
/// saved into a project. Each a step of its own.
pub fn linkPartImages(base_dir: []const u8) void {
    const dir = app.project_dir orelse return;
    const a = dvui.currentWindow().arena();
    const images = std.fs.path.join(a, &.{ dir, "images" }) catch return;
    const list = layout.linked.writeOut(&doc.state.model, a, dvui.io, base_dir, images) catch {
        app.tell("The part's images could not be written into the project's images folder. ");
        return;
    };
    for (list) |l| {
        switch (l.kind) {
            .image_file => {
                const id = doc.state.model.image_files.items[l.index].id;
                app.act(.linkImageFile, .{ id, l.path, @as([]const u8, &l.sha256) }) catch continue;
            },
            .reference => {
                const id = doc.state.model.spaces.items[l.space].images.items[l.index].id;
                app.act(.linkImage, .{ l.space, id, l.path, @as([]const u8, &l.sha256) }) catch continue;
            },
        }
        const full = std.fs.path.join(a, &.{ base_dir, l.path }) catch continue;
        noteProjectImage(full, &l.sha256);
    }
}

/// Linked images that could not be used on opening (missing, or changed
/// since they were linked), shown until answered. Owned.
pub var image_problems: std.ArrayList(ImageProblem) = .empty;

const ImageProblem = struct { kind: @FieldType(layout.linked.Problem, "kind"), id: layout.model.ObjectId, name: []u8, path: []u8, state: layout.linked.State, now: [64]u8, part_dir: []u8 };

fn clearImageProblems() void {
    for (image_problems.items) |p| {
        doc.state.gpa.free(p.name);
        doc.state.gpa.free(p.path);
        doc.state.gpa.free(p.part_dir);
    }
    image_problems.clearRetainingCapacity();
}

/// Reads the open part's linked images from their files (beside `path`,
/// the part's file), noting those that cannot be used.
pub fn loadLinkedImages(path: []const u8) void {
    const a = dvui.currentWindow().arena();
    const abs = platform.absolutePath(dvui.io, a, path) orelse path;
    const dir = std.fs.path.dirname(abs) orelse ".";
    const found = layout.linked.load(&doc.state.model, a, dvui.io, dir) catch return;
    for (found) |p| {
        image_problems.append(doc.state.gpa, .{
            .kind = p.kind,
            .id = p.id,
            .name = doc.state.gpa.dupe(u8, p.name) catch continue,
            .path = doc.state.gpa.dupe(u8, p.path) catch continue,
            .state = p.state,
            .now = p.now,
            .part_dir = doc.state.gpa.dupe(u8, dir) catch continue,
        }) catch {};
    }
    if (found.len > 0) {
        app.tell(std.fmt.bufPrint(&app.status_buf, "{d} linked image{s} could not be used: missing, or changed since linked. ", .{ found.len, if (found.len == 1) "" else "s" }) catch "Linked images could not be used. ");
        dvui.refresh(null, @src(), null);
    }
}

/// The notice for linked images that could not be used: which, and why.
/// Changed files are taken as they are now only when the user says so.
pub fn imageProblemsPrompt() void {
    const saved_group = app.pushGroup("dialog.linked-images");
    defer app.popGroup(saved_group);
    const n = image_problems.items.len;
    const rows: f32 = @floatFromInt(@min(n, 8));
    var fw = app.promptWindow(@src(), 17, 700, 170 + rows * 24) orelse return;
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    var changed: usize = 0;
    for (image_problems.items) |p| {
        if (p.state == .changed) changed += 1;
    }
    dvui.label(@src(), "{d} linked image{s} not used", .{ n, if (n == 1) "" else "s" }, .{ .font = dvui.Font.theme(.heading) });
    dvui.labelNoFmt(@src(), if (changed > 0) "A file was changed or replaced on disk since it was linked, or is missing:" else "These files are missing:", .{}, .{ .margin = .{ .y = 6 } });
    for (image_problems.items[0..@min(n, 8)], 0..) |p, k| {
        dvui.label(@src(), "{s}  ({s}): {s}", .{ p.name, p.path, switch (p.state) {
            .changed => "changed since it was linked, not used",
            .missing => "missing, not shown or made",
            .ok => "",
        } }, .{ .id_extra = k, .margin = .{ .x = 12 } });
    }
    if (n > 8) dvui.label(@src(), "and {d} more", .{n - 8}, .{ .margin = .{ .x = 12 } });
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
    defer row.deinit();
    if (changed > 0) app.keyButton(@src(), "use-the-files-as-they-are-now", 0, .{});
    app.keyButton(@src(), "ok", 0, .{});
    var done = app.dialogAnswered(kact("dialog.confirm")) or app.dialogAnswered(kact("dialog.cancel"));
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        if (inv.action != kact("dialog.confirm") and inv.action != kact("dialog.cancel")) continue;
        e.handle(@src(), fw.data());
        done = true;
    }
    if (done) {
        clearImageProblems();
        dvui.refresh(null, @src(), null);
    }
}

/// The changed linked images taken as their files are now: read again,
/// their hashes renewed (a step), the project's files too.
pub fn acceptChangedImages() void {
    const a = dvui.currentWindow().arena();
    for (image_problems.items) |p| {
        if (p.state != .changed) continue;
        const full = layout.linked.resolve(a, p.part_dir, p.path) catch continue;
        const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, full, a, .limited(256 << 20)) catch continue;
        const sha = layout.linked.put(bytes);
        switch (p.kind) {
            .image_file => app.act(.linkImageFile, .{ p.id, @as([]const u8, p.path), @as([]const u8, &sha) }) catch continue,
            .reference => {
                for (doc.state.model.spaces.items, 0..) |sp, si| for (sp.images.items) |im| if (im.id == p.id) {
                    app.act(.linkImage, .{ si, p.id, @as([]const u8, p.path), @as([]const u8, &sha) }) catch {};
                };
            },
        }
        noteProjectImage(full, &sha);
    }
    clearImageProblems();
    app.tell("The changed images are used as their files are now (unsaved). ");
}

/// Reads image file `path` into the document's images (Browser, Images):
/// what image fills paint with. Its index, or null (said why).
pub fn importImageFile(path: []const u8) ?usize {
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(256 << 20)) catch {
        app.tell("That file could not be read. ");
        return null;
    };
    defer doc.state.gpa.free(bytes);
    var pw: c_int = 0;
    var ph: c_int = 0;
    var channels: c_int = 0;
    const px = dvui.c.stbi_load_from_memory(bytes.ptr, @intCast(bytes.len), &pw, &ph, &channels, 4);
    if (px == null or pw <= 0 or ph <= 0) {
        app.tell("That is not an image Graven reads (" ++ layout.model.ImageFormat.names ++ "). ");
        return null;
    }
    defer dvui.c.stbi_image_free(px);
    // Its mean colour, standing for it where one colour must.
    const n: usize = @intCast(pw * ph);
    var sum: [3]u64 = .{ 0, 0, 0 };
    const step = @max(1, n / 65536);
    var seen: u64 = 0;
    var i: usize = 0;
    while (i < n) : (i += step) {
        for (0..3) |ch| sum[ch] += px[4 * i + ch];
        seen += 1;
    }
    const tint: layout.art.Color = .{ .r = @intCast(sum[0] / seen), .g = @intCast(sum[1] / seen), .b = @intCast(sum[2] / seen) };
    const base = std.fs.path.basename(path);
    const stem = base[0 .. base.len - std.fs.path.extension(base).len];
    // In a project, linked (the owner, 2026-12-04); else kept in the part.
    if (linkTarget(path, bytes)) |ln| {
        const ii = app.act(.addLinkedImageFile, .{ stem, ln.path, @as([]const u8, &ln.sha256), formatOf(bytes), @as(u32, @intCast(pw)), @as(u32, @intCast(ph)), tint, base }) catch {
            app.tell("The image could not be linked. ");
            return null;
        };
        app.tell(std.fmt.bufPrint(&app.status_buf, "Image linked from the project ({s}): choose it in an image fill. ", .{ln.path}) catch "Image linked from the project. ");
        return ii;
    }
    const ii = app.act(.addImageFile, .{ stem, bytes, formatOf(bytes), @as(u32, @intCast(pw)), @as(u32, @intCast(ph)), tint, base }) catch {
        app.tell("The image could not be kept. ");
        return null;
    };
    app.tell("Image kept in the document: choose it in an image fill. ");
    return ii;
}

/// The shown space's References layer (output none: shown, never made),
/// made at the top of its stack if it has none.
fn referenceLayer() ?layout.model.ObjectId {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    for (doc.state.model.spaces.items[doc.shown_space].layers.items, 0..) |l, li| {
        if (std.mem.eql(u8, doc.state.model.nameOf(l), "References") and doc.state.model.layerLook(doc.shown_space, li).output == .none) return l.id;
    }
    const li = app.act(.addLayer, .{ doc.shown_space, @as([]const u8, "References") }) catch return null;
    var look = doc.state.model.layerLook(doc.shown_space, li);
    look.output = .none;
    app.act(.setLayer, .{ doc.shown_space, li, @as([]const u8, "References"), look }) catch return null;
    return doc.state.model.spaces.items[doc.shown_space].layers.items[li].id;
}

/// Reads image file `path` and places it in the shown space, as a
/// reference image.
pub fn placeImage(path: []const u8) void {
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(256 << 20)) catch {
        app.tell("That file could not be read. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
    var pw: c_int = 0;
    var ph: c_int = 0;
    var channels: c_int = 0;
    if (dvui.c.stbi_info_from_memory(bytes.ptr, @intCast(bytes.len), &pw, &ph, &channels) == 0 or pw <= 0 or ph <= 0) {
        app.tell("That is not an image Graven reads (" ++ layout.model.ImageFormat.names ++ "). ");
        return;
    }
    // At 150 dpi, centred in the view.
    const w = @as(f64, @floatFromInt(pw)) / 150.0 * 25.4;
    const hgt = w * @as(f64, @floatFromInt(ph)) / @as(f64, @floatFromInt(pw));
    const at: geom.Point = .{ .x = doc.state.view.cx - w / 2, .y = doc.state.view.cy - hgt / 2 };
    const box: geom.Box = .{ .x0 = at.x, .y0 = at.y, .x1 = at.x + w, .y1 = at.y + hgt };
    // A placed image is a reference to trace over (the owner, 2026-12-02):
    // on the space's References layer, which is shown but never made.
    // Images that are made go through image fills.
    const layer = referenceLayer() orelse {
        app.tell("The References layer could not be made. ");
        return;
    };
    const ii = if (linkTarget(path, bytes)) |ln|
        app.act(.addLinkedImage, .{ doc.shown_space, std.fs.path.basename(path), ln.path, @as([]const u8, &ln.sha256), formatOf(bytes), @as(u32, @intCast(pw)), @as(u32, @intCast(ph)), box, layer }) catch {
            app.tell("The image could not be placed. ");
            return;
        }
    else
        app.act(.addImage, .{ doc.shown_space, std.fs.path.basename(path), bytes, formatOf(bytes), @intCast(pw), @intCast(ph), box, layer }) catch {
            app.tell("The image could not be placed. ");
            return;
        };
    doc.state.context = .{ .image = .{ .space = doc.shown_space, .index = ii } };
    app.tell("A reference image, at 150 dpi, on the References layer (never made): set its width in its properties. ");
}

/// The format of bytes the decoder has read: by their signature, else
/// TGA (which has none).
fn formatOf(bytes: []const u8) layout.model.ImageFormat {
    return layout.model.ImageFormat.sniff(bytes) orelse .tga;
}

pub fn imageAt(space: usize, index: usize) ?layout.model.Image {
    if (space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[space].images.items;
    return if (index < list.len) list[index] else null;
}

/// The images of space `space` on layer `layer`, at their physical size,
/// blended as the layer says.
pub fn drawImages(area: dvui.Rect.Physical, space: usize, layer: layout.model.ObjectId, blend: layout.model.Blend) void {
    const sp = doc.state.model.spaces.items[space];
    const px = dvui.windowNaturalScale();
    for (sp.images.items, 0..) |im, ii| {
        if ((if (doc.state.model.layerOf(space, im.uid) == .none) sp.base_layer else doc.state.model.layerOf(space, im.uid)) != layer) continue;
        const r = doc.state.view.rect(area, im.box(doc.state.model.posOf(im)));
        const src: dvui.ImageSource = .{ .imageFile = .{ .bytes = im.data, .name = doc.state.model.nameOf(im) } };
        const tex = src.getTexture() catch {
            r.stroke(.square, .{ .thickness = px, .color = .{ .color = app.colors.overflow } });
            continue;
        };
        if (dvui.backend.kind == .sdl3) _ = dvui.backend.c.SDL_SetTextureBlendMode(@ptrCast(@alignCast(tex.ptr)), canvas_layers.sdlBlend(blend));
        // The layer's opacity in the image's own colour: drawing may be
        // replayed after the current alpha is back to 1.
        const a = dvui.currentWindow().alpha;
        dvui.alphaSet(1);
        // The display's white level dims it; its gamma cannot reach pixels.
        dvui.renderTexture(tex, .{ .r = r, .s = px }, .{ .colormod = app.docColor(.{ .r = 255, .g = 255, .b = 255 }).opacity(a) }) catch {};
        dvui.alphaSet(a);
        const sel = switch (doc.state.context) {
            .image => |c| c.space == space and c.index == ii,
            else => false,
        };
        if (sel) canvas_tracks.marchingBox(area, im.box(doc.state.model.posOf(im)), app.colors.select, 2 * px);
    }
}

/// The top-most image of the shown space under `at` on an open layer.
pub fn imageUnder(at: geom.Point) ?app.Context {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    const sp = doc.state.model.spaces.items[doc.shown_space];
    var hit: ?app.Context = null;
    var hit_layer: usize = 0;
    for (sp.images.items, 0..) |im, ii| {
        if (!canvas_pick.contains(im.box(doc.state.model.posOf(im)), at) or !canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, im.uid))) continue;
        const li = sp.layerIndex(doc.state.model.layerOf(doc.shown_space, im.uid)) orelse 0;
        if (hit == null or li >= hit_layer) {
            hit = .{ .image = .{ .space = doc.shown_space, .index = ii } };
            hit_layer = li;
        }
    }
    return hit;
}
