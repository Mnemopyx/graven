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
const app = @import("../main.zig");

/// Draws the glyphs of render `r`, placed at worksheet point `at`, from the
/// glyph atlas. False (nothing drawn) when one is too large to raster, so
/// the caller draws the label from its outlines.
pub fn drawLabelGlyphs(area: dvui.Rect.Physical, r: *const layout.Render, at: geom.Point, ink: dvui.Color) bool {
    return drawRenderGlyphs(area, r, PxFrame.ofView(area, at), ink);
}

/// Where a render's mm go on screen: x right and y up from a pixel origin,
/// `s` pixels a mm. The canvas's view is one (with a label's place folded
/// in); a sheet's cell is another, so both draw text by the same path.
pub const PxFrame = struct {
    ox: f64,
    oy: f64,
    s: f64,
    /// A linear map before it is placed (a turned track's label).
    lin: geom.Affine = .identity,

    /// The same, mapped first by `m`'s linear part.
    pub fn mapped(f: PxFrame, m: geom.Affine) PxFrame {
        var o = f;
        o.lin = m;
        o.lin.e = 0;
        o.lin.f = 0;
        return o;
    }

    /// Canvas view `state.view` in `area`, offset to worksheet point `at`.
    pub fn ofView(area: dvui.Rect.Physical, at: geom.Point) PxFrame {
        const v = doc.state.view;
        return .{
            .ox = area.x + area.w / 2 + (at.x - v.cx) * v.ppm,
            .oy = area.y + area.h / 2 - (at.y - v.cy) * v.ppm,
            .s = v.ppm,
        };
    }

    pub fn px(f: PxFrame, p: geom.Point) dvui.Point.Physical {
        const q = f.lin.apply(p);
        const x = q.x;
        const y = q.y;
        return .{ .x = @floatCast(f.ox + x * f.s), .y = @floatCast(f.oy - y * f.s) };
    }
};

/// Draws the glyphs of render `r` through frame `fr` from the glyph atlas,
/// skipping those outside `area`. False (nothing drawn) when one is too
/// large to raster, so the caller draws it from its outlines.
pub fn drawRenderGlyphs(area: dvui.Rect.Physical, r: *const layout.Render, fr: PxFrame, ink: dvui.Color) bool {
    const faces = app.faceTable();
    const lifo = dvui.currentWindow().lifo();
    const ga = app.glyphAtlas();
    var quads: std.ArrayList(glyphs.Quad) = .empty;
    defer quads.deinit(lifo);
    const ppm: f64 = fr.s;
    const Map = struct {
        m: geom.Affine,
        fr: PxFrame,
        pub fn map(self: @This(), q: geom.Point) dvui.Point.Physical {
            return self.fr.px(self.m.apply(q));
        }
    };
    // Each grapheme (a Unicode extended grapheme cluster: a letter, or a
    // base and its combining marks; the glyphs shaping sets for one source
    // byte in one element) is rastered and drawn whole, one quad: the
    // grapheme is the unit of raster caching, never a word (the owner,
    // 2026-12-11).
    var marks_buf: [glyphs.max_marks]glyphs.Mark = undefined;
    var i: usize = 0;
    while (i < r.items.len) {
        const g = switch (r.items[i]) {
            .glyph => |g| g,
            .path => {
                i += 1;
                continue;
            },
        };
        i += 1;
        if (g.face >= faces.len) return false;
        const face = faces[g.face];
        const m = g.transform;
        const inv_m = m.inverse();
        var n_marks: usize = 0;
        while (i < r.items.len) : (i += 1) {
            const mg = switch (r.items[i]) {
                .glyph => |mg| mg,
                .path => break,
            };
            if (mg.element != g.element or mg.source != g.source or mg.faint != g.faint or mg.grow != g.grow) break;
            if (mg.face >= faces.len) return false;
            // A grapheme longer than a raster takes: drawn exactly.
            if (n_marks == glyphs.max_marks) return false;
            const im = inv_m orelse return false;
            marks_buf[n_marks] = .{ .face = faces[mg.face], .gid = mg.gid, .rel = mg.transform.then(im) };
            n_marks += 1;
        }
        const marks = marks_buf[0..n_marks];
        // mm per font unit (the transform's scale, rotation aside).
        const mm = @sqrt(@abs(m.a * m.d - m.b * m.c));
        if (!(mm > 0)) continue;
        const map: Map = .{ .m = m, .fr = fr };
        // Off the canvas: nothing to draw, and no field or raster made for it.
        {
            const ob = glyphs.graphemeBounds(face, g.gid, marks) catch return false;
            if (ob.isEmpty()) continue;
            var lo: dvui.Point.Physical = .{ .x = std.math.inf(f32), .y = std.math.inf(f32) };
            var hi: dvui.Point.Physical = .{ .x = -std.math.inf(f32), .y = -std.math.inf(f32) };
            const pad = g.grow / mm;
            for ([_]geom.Point{ .{ .x = ob.x0 - pad, .y = ob.y0 - pad }, .{ .x = ob.x1 + pad, .y = ob.y0 - pad }, .{ .x = ob.x1 + pad, .y = ob.y1 + pad }, .{ .x = ob.x0 - pad, .y = ob.y1 + pad } }) |c| {
                const q = map.map(c);
                lo = .{ .x = @min(lo.x, q.x), .y = @min(lo.y, q.y) };
                hi = .{ .x = @max(hi.x, q.x), .y = @max(hi.y, q.y) };
            }
            if (hi.x < area.x - 2 or lo.x > area.x + area.w + 2 or hi.y < area.y - 2 or lo.y > area.y + area.h + 2) continue;
        }
        // Upright, a quarter turn or a mirror of it (no slant, no other
        // angle): on the pixel grid, texel for pixel, never resampled.
        const lin = m.then(fr.lin);
        const turn = glyphs.GridTurn.of(lin.a, -lin.b, lin.c, -lin.d);
        const color: dvui.Color.PMA = .fromColor(if (g.faint) ink.opacity(0.35) else ink);
        if (turn) |t| {
            const o0 = t.local(map.map(.{ .x = 0, .y = 0 }));
            // The origin's pixel, its phase along the glyph's x in
            // quarters, the baseline on the nearest pixel row.
            const fx = @floor(o0[0]);
            var phase: f32 = @round((o0[0] - fx) * 4);
            var px = fx;
            if (phase >= 4) {
                phase = 0;
                px += 1;
            }
            const py = @round(o0[1]);
            const mm_lin = @sqrt(@abs(lin.a * lin.d - lin.b * lin.c));
            if (ga.alignedGraphemeSlot(face, g.gid, marks, mm_lin * ppm, g.grow / mm_lin, @intFromFloat(phase)) catch return false) |sl| {
                quads.append(lifo, glyphs.alignedQuadTurned(sl, t, px, py, color)) catch return false;
                continue;
            }
        } else if (ga.graphemeSlot(face, g.gid, marks, mm * ppm, g.grow / mm) catch return false) |sl| {
            quads.append(lifo, glyphs.quad(sl, map, color)) catch return false;
            continue;
        }
        // Too large to raster (blank sorts were skipped above): outlines.
        return false;
    }
    glyphs.drawQuads(ga, lifo, quads.items);
    return true;
}

/// An informational fill: a mark on the screen that says what an area
/// means (a cutout, a hole), never part of the design or its output. It
/// is in screen units (the owner, 2026-12-04), so it reads the same at any
/// zoom: a translucent tint, a hatch of lines `spacing` apart and `width`
/// wide at `angle`, and an outline, all in logical pixels. The hatch is
/// anchored to the worksheet's origin, so it pans with the content.
pub const InfoFill = struct {
    colour: dvui.Color,
    /// Degrees, anticlockwise from the screen's x axis.
    angle: f32 = 45,
    spacing: f32 = 6,
    width: f32 = 1,
    /// The tint's opacity under the hatch (0: none).
    tint: f32 = 0.14,
    /// The outline's width (0: none, when something else draws the edge).
    edge: f32 = 1.5,

    /// A cutout or a hole through what it is in.
    pub fn cutout() InfoFill {
        return .{ .colour = app.colors.panel_edge };
    }
};

/// Draws informational fill `style` over the area inside closed polylines
/// `loops` (worksheet mm, placed at `at`; even-odd).
pub fn infoFill(area: dvui.Rect.Physical, loops: []const []const geom.Point, at: geom.Point, style: InfoFill) void {
    const arena = dvui.currentWindow().arena();
    const px_loops = arena.alloc([]const geom.Point, loops.len) catch return;
    for (loops, px_loops) |l, *o| {
        const pts = arena.alloc(geom.Point, l.len) catch return;
        for (l, pts) |q, *p| {
            const v = doc.state.view.toPx(area, .{ .x = q.x + at.x, .y = q.y + at.y });
            p.* = .{ .x = v.x, .y = v.y };
        }
        o.* = pts;
    }
    const origin = doc.state.view.toPx(area, .{ .x = 0, .y = 0 });
    infoFillPx(px_loops, .{ .x = origin.x, .y = origin.y }, style);
}

/// `infoFill` over loops already in physical pixels, its hatch anchored
/// at pixel `anchor`.
pub fn infoFillPx(loops: []const []const geom.Point, anchor: geom.Point, style: InfoFill) void {
    const ns: f64 = dvui.windowNaturalScale();
    const arena = dvui.currentWindow().arena();
    var box: geom.Box = .{ .x0 = std.math.inf(f64), .y0 = std.math.inf(f64), .x1 = -std.math.inf(f64), .y1 = -std.math.inf(f64) };
    for (loops) |l| for (l) |p| {
        box.x0 = @min(box.x0, p.x);
        box.y0 = @min(box.y0, p.y);
        box.x1 = @max(box.x1, p.x);
        box.y1 = @max(box.y1, p.y);
    };
    if (!(box.x1 > box.x0) or !(box.y1 > box.y0)) return;
    // The tint, under the hatch.
    if (style.tint > 0) if (geom.fill.nonzero(arena, loops, 0.01)) |region| {
        const pma: dvui.Color.PMA = .fromColor(style.colour.opacity(style.tint));
        const lifo = dvui.currentWindow().lifo();
        const Index = dvui.Vertex.Index;
        const batch = 20000;
        var from: usize = 0;
        while (from < region.triangles.len) : (from += batch) {
            const tris = region.triangles[from..@min(from + batch, region.triangles.len)];
            var b = dvui.Triangles.Builder.init(lifo, 3 * tris.len, 3 * tris.len) catch break;
            defer b.deinit(lifo);
            for (tris, 0..) |t, k| {
                var v: [3]dvui.Point.Physical = undefined;
                for (t, &v) |q, *o| o.* = .{ .x = @floatCast(q.x), .y = @floatCast(q.y) };
                for (v) |pos| b.appendVertex(.{ .pos = pos, .col = pma });
                const i: Index = @intCast(3 * k);
                b.appendTriangles(&ccw(v[0], v[1], v[2], i, i + 1, i + 2));
            }
            dvui.renderTriangles(b.build_unowned(), null) catch {};
        }
    } else |_| {};
    // The hatch: lines along `d`, `spacing` apart across it (along `n`),
    // each cut to the loops by even-odd crossings. Screen y runs down, so
    // anticlockwise on screen turns `d` upward.
    const spacing = @max(2, style.spacing) * ns;
    const th = @as(f64, style.angle) * std.math.pi / 180;
    const d: geom.Point = .{ .x = @cos(th), .y = -@sin(th) };
    const n: geom.Point = .{ .x = -d.y, .y = d.x };
    var lo = std.math.inf(f64);
    var hi = -std.math.inf(f64);
    for ([_]geom.Point{ .{ .x = box.x0, .y = box.y0 }, .{ .x = box.x1, .y = box.y0 }, .{ .x = box.x0, .y = box.y1 }, .{ .x = box.x1, .y = box.y1 } }) |c| {
        const s = (c.x - anchor.x) * n.x + (c.y - anchor.y) * n.y;
        lo = @min(lo, s);
        hi = @max(hi, s);
    }
    const k0 = @ceil(lo / spacing);
    const k1 = @floor(hi / spacing);
    if (k1 - k0 > 4000) return;
    const thick: f32 = @floatCast(@max(0.5, style.width) * ns);
    var ts: std.ArrayList(f64) = .empty;
    var k = k0;
    while (k <= k1) : (k += 1) {
        const off = k * spacing;
        // The line: anchor + n·off + d·t.
        const base: geom.Point = .{ .x = anchor.x + n.x * off, .y = anchor.y + n.y * off };
        ts.clearRetainingCapacity();
        for (loops) |l| {
            if (l.len < 2) continue;
            var prev = l[l.len - 1];
            for (l) |p| {
                const sp = (prev.x - base.x) * n.x + (prev.y - base.y) * n.y;
                const sp2 = (p.x - base.x) * n.x + (p.y - base.y) * n.y;
                if ((sp < 0) != (sp2 < 0)) {
                    const f = sp / (sp - sp2);
                    const x: geom.Point = .{ .x = prev.x + (p.x - prev.x) * f, .y = prev.y + (p.y - prev.y) * f };
                    ts.append(arena, (x.x - base.x) * d.x + (x.y - base.y) * d.y) catch return;
                }
                prev = p;
            }
        }
        std.mem.sort(f64, ts.items, {}, std.sort.asc(f64));
        var i: usize = 0;
        while (i + 1 < ts.items.len) : (i += 2) {
            const a = ts.items[i];
            const b = ts.items[i + 1];
            const pts = arena.alloc(dvui.Point.Physical, 2) catch return;
            pts[0] = .{ .x = @floatCast(base.x + d.x * a), .y = @floatCast(base.y + d.y * a) };
            pts[1] = .{ .x = @floatCast(base.x + d.x * b), .y = @floatCast(base.y + d.y * b) };
            dvui.Path.stroke(.{ .points = pts }, .{ .thickness = thick, .color = .{ .color = style.colour } });
        }
    }
    // Its outline.
    if (style.edge > 0) for (loops) |l| {
        if (l.len < 2) continue;
        const pts = arena.alloc(dvui.Point.Physical, l.len) catch return;
        for (l, pts) |q, *o| o.* = .{ .x = @floatCast(q.x), .y = @floatCast(q.y) };
        dvui.Path.stroke(.{ .points = pts }, .{ .thickness = @floatCast(style.edge * ns), .color = .{ .color = style.colour }, .closed = true });
    };
}

/// Fills a resolved region placed at worksheet point `at`: its triangles as
/// they are, then a band one pixel wide fading out past each loop, for
/// antialiasing.
pub fn fillRegion(area: dvui.Rect.Physical, region: geom.fill.Region, at: geom.Point, paint: Paint) void {
    fillRegionIn(region, PxFrame.ofView(area, at), paint);
}

/// Fills a resolved region through frame `fr` (see `fillRegion`).
pub fn fillRegionIn(region: geom.fill.Region, fr: PxFrame, paint: Paint) void {
    const lifo = dvui.currentWindow().lifo();
    // An image fill: its pixels through its map, else its tint.
    const tex = paint.texture();
    const Index = dvui.Vertex.Index;
    // Vertex indices may be 16-bit: the triangles go in batches.
    const batch = 20000;
    var from: usize = 0;
    while (from < region.triangles.len) : (from += batch) {
        const tris = region.triangles[from..@min(from + batch, region.triangles.len)];
        var b = dvui.Triangles.Builder.init(lifo, 3 * tris.len, 3 * tris.len) catch return;
        defer b.deinit(lifo);
        for (tris, 0..) |t, k| {
            var v: [3]dvui.Point.Physical = undefined;
            for (t, &v) |q, *out| out.* = fr.px(q);
            for (v, t) |pos, q| b.appendVertex(.{ .pos = pos, .col = paint.at(q, tex != null), .uv = paint.uv(q) });
            const i: Index = @intCast(3 * k);
            b.appendTriangles(&ccw(v[0], v[1], v[2], i, i + 1, i + 2));
        }
        dvui.renderTriangles(b.build_unowned(), tex) catch {};
    }
    for (region.loops) |loop| {
        if (loop.len < 3 or loop.len > 30000) continue;
        const n = loop.len;
        var b = dvui.Triangles.Builder.init(lifo, 2 * n, 6 * n) catch return;
        defer b.deinit(lifo);
        const pts = lifo.alloc(dvui.Point.Physical, n) catch return;
        defer lifo.free(pts);
        for (loop, pts) |q, *out| out.* = fr.px(q);
        for (pts, 0..) |p, i| {
            // Loops keep the filled side on their left, so outward is to
            // the right of each edge.
            const out_in = outward(pts[(i + n - 1) % n], p);
            const out_next = outward(p, pts[(i + 1) % n]);
            var nx = (out_in.x + out_next.x) / 2;
            var ny = (out_in.y + out_next.y) / 2;
            // Mitred, within reason.
            const d2 = nx * nx + ny * ny;
            if (d2 > 1e-6) {
                nx /= d2;
                ny /= d2;
            }
            const len = @sqrt(nx * nx + ny * ny);
            if (len > 2) {
                nx *= 2 / len;
                ny *= 2 / len;
            }
            b.appendVertex(.{ .pos = p, .col = paint.at(loop[i], tex != null), .uv = paint.uv(loop[i]) });
            b.appendVertex(.{ .pos = .{ .x = p.x + nx, .y = p.y + ny }, .col = .transparent, .uv = paint.uv(loop[i]) });
        }
        for (0..n) |i| {
            const j = (i + 1) % n;
            const ii: Index = @intCast(2 * i);
            const jj: Index = @intCast(2 * j);
            const v = b.vertexes.items;
            b.appendTriangles(&ccw(v[ii].pos, v[ii + 1].pos, v[jj].pos, ii, ii + 1, jj));
            b.appendTriangles(&ccw(v[ii + 1].pos, v[jj + 1].pos, v[jj].pos, ii + 1, jj + 1, jj));
        }
        dvui.renderTriangles(b.build_unowned(), tex) catch {};
    }
}

/// What fills a region: one colour, or a tile art fill, whose gradient is
/// in the region's own frame (before `at` moves it).
const Paint = union(enum) {
    flat: dvui.Color,
    art: layout.art.Fill,

    /// The premultiplied colour at `q`, in the region's frame (`textured`:
    /// an image's pixels are drawn, tinted only by the display's white).
    fn at(p: Paint, q: geom.Point, textured: bool) dvui.Color.PMA {
        const c: dvui.Color = if (textured) app.docColor(.{ .r = 255, .g = 255, .b = 255 }) else switch (p) {
            .flat => |c| c,
            .art => |f| if (f.at(q)) |ac| app.docColor(.{ .r = ac.r, .g = ac.g, .b = ac.b, .a = ac.a }) else .transparent,
        };
        return .fromColor(c.opacity(dvui.currentWindow().alpha));
    }

    /// An image fill's texture, when it has one to hand.
    fn texture(p: Paint) ?dvui.Texture {
        return switch (p) {
            .art => |f| if (f == .image) imageFileTexture(f.image.image) else null,
            else => null,
        };
    }

    /// Where `q` (the region's frame) falls in an image fill's image.
    fn uv(p: Paint, q: geom.Point) @Vector(2, f32) {
        return switch (p) {
            .art => |f| if (f == .image) uvOf(f.image.uv, q) else @splat(0),
            else => @splat(0),
        };
    }
};

pub fn uvOf(m: geom.Affine, q: geom.Point) @Vector(2, f32) {
    const t = m.apply(q);
    return .{ @floatCast(t.x), @floatCast(t.y) };
}

/// The texture of the document's image file `id` (made once from its
/// bytes, and kept by DVUI); null when it is gone or cannot be read.
pub fn imageFileTexture(id: layout.model.ObjectId) ?dvui.Texture {
    const i = doc.state.model.imageFileIndex(id) orelse return null;
    const f = doc.state.model.image_files.items[i];
    const src: dvui.ImageSource = .{ .imageFile = .{ .bytes = f.data, .name = f.name } };
    return src.getTexture() catch null;
}

/// The unit normal to the right of the edge from `p` to `q`, on screen.
fn outward(p: dvui.Point.Physical, q: dvui.Point.Physical) dvui.Point.Physical {
    const dx = q.x - p.x;
    const dy = q.y - p.y;
    const len = @sqrt(dx * dx + dy * dy);
    if (len == 0) return .{ .x = 0, .y = 0 };
    return .{ .x = -dy / len, .y = dx / len };
}

/// A triangle's indices in the order DVUI draws (counter-clockwise, y down).
pub fn ccw(p0: dvui.Point.Physical, p1: dvui.Point.Physical, p2: dvui.Point.Physical, a: dvui.Vertex.Index, b: dvui.Vertex.Index, c: dvui.Vertex.Index) [3]dvui.Vertex.Index {
    const cross = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x);
    return if (cross <= 0) .{ a, b, c } else .{ a, c, b };
}

/// View › Show text construction: text as outlines over a translucent fill,
/// with every element's frame lines, the anchor and the ink box.
pub var show_construction = false;

pub const construction = struct {
    const ascender: dvui.Color = .{ .r = 0x7a, .g = 0x5c, .b = 0xc4 };
    const cap: dvui.Color = .{ .r = 0x2e, .g = 0x7d, .b = 0xc2 };
    const x_height: dvui.Color = .{ .r = 0x2a, .g = 0x9d, .b = 0x8f };
    pub const baseline: dvui.Color = .{ .r = 0xd1, .g = 0x4b, .b = 0x2a };
    const descender: dvui.Color = .{ .r = 0xb0, .g = 0x7a, .b = 0x2c };
    const box: dvui.Color = .{ .r = 0x88, .g = 0x88, .b = 0x88 };
};

/// One label's construction: for each element (a run in one face and size,
/// scripts included), its ascender, cap height, x-height, baseline and
/// descender across its advance; the label's ink box; and its anchor, the
/// label frame's origin, as a small cross. `at` is where the label frame's
/// panel sits on the worksheet.
pub fn drawConstruction(area: dvui.Rect.Physical, l: layout.place.PlacedLabel, at: geom.Point) void {
    const px = dvui.windowNaturalScale();
    const ox = at.x + l.origin.x;
    const oy = at.y + l.origin.y;
    for (l.render.elements) |e| {
        const face = app.faceTable()[e.face orelse 0];
        const cap_units = (face.capHeight() catch null) orelse continue;
        const k = e.cap_height / cap_units;
        const ext = face.extents();
        const x0 = ox + e.origin.x;
        const x1 = x0 + e.advance;
        const base = oy + e.origin.y;
        const xh = face.xHeight() catch null;
        const lines = [_]struct { y: ?f64, color: dvui.Color }{
            .{ .y = base + ext.ascender * k, .color = construction.ascender },
            .{ .y = base + e.cap_height, .color = construction.cap },
            .{ .y = if (xh) |v| base + v * k else null, .color = construction.x_height },
            .{ .y = base, .color = construction.baseline },
            .{ .y = base + ext.descender * k, .color = construction.descender },
        };
        for (lines) |line| {
            const y = line.y orelse continue;
            const a = doc.state.view.toPx(area, .{ .x = x0, .y = y });
            const b = doc.state.view.toPx(area, .{ .x = x1, .y = y });
            dvui.Path.stroke(.{ .points = &.{ a, b } }, .{ .thickness = px, .color = .{ .color = line.color.opacity(0.8) } });
        }
    }
    if (!l.render.ink.isEmpty()) {
        const ink = l.render.ink;
        doc.state.view.rect(area, .{ .x0 = ox + ink.x0, .y0 = oy + ink.y0, .x1 = ox + ink.x1, .y1 = oy + ink.y1 }).stroke(.square, .{ .thickness = px, .color = .{ .color = construction.box.opacity(0.7) } });
    }
    const c = doc.state.view.toPx(area, .{ .x = ox, .y = oy });
    const r: f32 = 4 * px;
    const mark: dvui.ColorOrGradient = .{ .color = construction.baseline };
    dvui.Path.stroke(.{ .points = &.{ .{ .x = c.x - r, .y = c.y }, .{ .x = c.x + r, .y = c.y } } }, .{ .thickness = 1.5 * px, .color = mark });
    dvui.Path.stroke(.{ .points = &.{ .{ .x = c.x, .y = c.y - r }, .{ .x = c.x, .y = c.y + r } } }, .{ .thickness = 1.5 * px, .color = mark });
}
