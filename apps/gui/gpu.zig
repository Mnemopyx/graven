//! Drawing through the GPU (decided 2026-11-29, the owner: "select the
//! driver at runtime based upon availability").
//!
//! Graven stays on DVUI's SDL3 backend, which draws through an SDL
//! renderer. SDL picks the renderer's driver when the window is made; Graven
//! asks for SDL's "gpu" driver first (SDL GPU: Vulkan, Direct3D 12 or Metal)
//! and then every other driver this SDL has, in SDL's own order, so a
//! machine without SDL GPU (a virtual machine, remote desktop, an old
//! graphics chip) still gets a window, drawn through OpenGL, Direct3D 11 or
//! in software. `SDL_RENDER_DRIVER` in the environment still wins (e.g.
//! `SDL_RENDER_DRIVER=opengl` to try the fallback).
//!
//! On the gpu driver, the SDL GPU device behind the renderer is Graven's to
//! use as well (`device`): the 3D manufacturing views draw there with their
//! own depth buffer and shaders, into a texture the renderer shows.

const std = @import("std");
const dvui = @import("dvui");
const v3 = @import("graven_layout").geom.v3;

/// Before SDL makes the window: SDL's gpu driver first, then the rest.
pub fn chooseDriver() void {
    if (dvui.backend.kind != .sdl3) return;
    const c = dvui.backend.c;
    var buf: [256]u8 = undefined;
    var len: usize = 0;
    const first = "gpu";
    @memcpy(buf[0..first.len], first);
    len = first.len;
    const n = c.SDL_GetNumRenderDrivers();
    var i: c_int = 0;
    while (i < n) : (i += 1) {
        const np = c.SDL_GetRenderDriver(i);
        if (np == null) continue;
        const name = std.mem.span(np);
        if (std.mem.eql(u8, name, first)) continue;
        if (len + 1 + name.len + 1 > buf.len) break;
        buf[len] = ',';
        @memcpy(buf[len + 1 ..][0..name.len], name);
        len += 1 + name.len;
    }
    buf[len] = 0;
    _ = c.SDL_SetHint(c.SDL_HINT_RENDER_DRIVER, @ptrCast(&buf));
}

fn renderer() ?*dvui.backend.c.SDL_Renderer {
    if (dvui.backend.kind != .sdl3) return null;
    return dvui.currentWindow().backend.impl.renderer;
}

/// The SDL GPU device behind the window's renderer, when it draws through
/// SDL GPU.
pub fn device() ?*dvui.backend.c.SDL_GPUDevice {
    const r = renderer() orelse return null;
    return dvui.backend.c.SDL_GetGPURendererDevice(r);
}

/// What draws the window, for people: "SDL GPU (vulkan)", "opengl", ….
pub fn describe(buf: []u8) []const u8 {
    if (dvui.backend.kind != .sdl3) return "a test backend";
    const c = dvui.backend.c;
    const r = renderer() orelse return "unknown";
    const np = c.SDL_GetRendererName(r);
    if (np == null) return "unknown";
    const name = std.mem.span(np);
    if (device()) |d| {
        const p = c.SDL_GetGPUDeviceDriver(d);
        const drv: []const u8 = if (p != null) std.mem.span(p) else "?";
        return std.fmt.bufPrint(buf, "SDL GPU ({s})", .{drv}) catch name;
    }
    return std.fmt.bufPrint(buf, "{s} (no SDL GPU here)", .{name}) catch name;
}

/// Said once at start, for the log.
pub fn report() void {
    var buf: [96]u8 = undefined;
    std.log.info("drawing through {s}", .{describe(&buf)});
}

// ---------------------------------------------------------------------------
// The 3D views' meshes on the GPU.
//
// On SDL's gpu driver, a 3D view's mesh is uploaded once (when it or the
// display correction changes) and drawn each frame by Graven's own pipeline,
// with a depth buffer and 4× multisampling, into a texture the SDL renderer
// then shows in the view like any image. Occlusion is exact, whatever the
// shapes. Elsewhere (no SDL GPU, or no shaders for its driver) `drawMesh`
// answers false and the view draws on the CPU as before.

const c3 = if (dvui.backend.kind == .sdl3) dvui.backend.c else struct {};

/// A mesh vertex as the pipeline reads it: position (mm), the face's
/// normal, colour (sRGB, display correction applied).
pub const MeshVertex = extern struct {
    pos: [3]f32,
    /// The surface's normal there (smooth across a face, OCCT's per-face
    /// nodes kept apart at creases).
    normal: [3]f32,
    colour: [4]u8,
    /// Its part's finish (`FabColour.look`), 0..255: gloss, metallic; then
    /// 255 where it goes up with what comes away (`Scene.lift`).
    look: [4]u8 = .{ 89, 0, 0, 0 },
};

/// A feature edge's vertex: the segment's two ends (mm), which corner of
/// its quad this is (end 0 or 1, side -1 or 1), and its colour. A
/// silhouette candidate (an edge inside a curved face) carries its two
/// triangles' normals and is drawn only where one faces the viewer and
/// the other away; a feature edge's are zero (always drawn).
pub const EdgeVertex = extern struct {
    p0: [3]f32,
    p1: [3]f32,
    corner: [2]f32,
    colour: [4]u8,
    n0: [3]f32 = .{ 0, 0, 0 },
    n1: [3]f32 = .{ 0, 0, 0 },
    /// 1: it goes up with what comes away (`Scene.lift`).
    lift: f32 = 0,
};

/// A move a machine program makes, drawn solid (`shaders/bead.vert`): its
/// top's ends (mm), how wide and high it is.
pub const Bead = extern struct { p0: [3]f32, p1: [3]f32, size: [2]f32 };

/// How many sets of beads are held at once (`uploadBeads`).
pub const max_beads = 4;

/// A set of beads as a view draws it.
pub const BeadDraw = struct {
    set: usize,
    /// Which of them, as runs `.{from, to}`.
    runs: []const [2]u32,
    /// The one the playhead is on, drawn as far as `along` (0 to 1).
    last: u32 = std.math.maxInt(u32),
    along: f32 = 1,
    /// Where their own origin is, mm.
    at: [3]f32 = .{ 0, 0, 0 },
    /// The least width drawn, mm.
    least: f32 = 0,
    /// Close enough for their round ends to show.
    near: bool = true,
};

/// What a view draws besides its mesh.
pub const Scene = struct {
    /// Whether the mesh uploaded is drawn.
    mesh: bool = true,
    beads: []const BeadDraw = &.{},
    /// How far up what comes away is, mm.
    lift: f32 = 0,
    /// Whether what `uploadProps` holds is drawn.
    props: bool = false,
};

/// A bead's triangles, by its corners (`shaders/bead.vert`): the tube, then
/// its round ends. (`bead_far` of them are the tube.)
const bead_index: [bead_near]u16 = blk: {
    var out: [bead_near]u16 = undefined;
    var n: usize = 0;
    const add = struct {
        fn f(o: *[bead_near]u16, k: *usize, t: []const u16) void {
            for (t) |x| {
                o[k.*] = x;
                k.* += 1;
            }
        }
    }.f;
    for (0..6) |i| {
        const j = (i + 1) % 6;
        add(&out, &n, &.{ i, i + 15, j + 15, i, j + 15, j });
    }
    for ([_]u16{ 0, 15 }) |e| {
        // Round the end from its left to its right: upper, middle, lower.
        const round = [5][3]u16{ .{ 0, 5, 4 }, .{ 6, 7, 8 }, .{ 9, 10, 11 }, .{ 12, 13, 14 }, .{ 1, 2, 3 } };
        for (1..4) |i| for ([_]usize{ 0, 2 }) |level| {
            add(&out, &n, &.{ e + round[0][level], e + round[i][level], e + round[i + 1][level] });
        };
        for (0..4) |i| for (0..2) |level| {
            const a = e + round[i][level];
            const b = e + round[i + 1][level];
            const c = e + round[i][level + 1];
            const d = e + round[i + 1][level + 1];
            add(&out, &n, &.{ a, c, d, a, d, b });
        };
    }
    std.debug.assert(n == bead_near);
    break :blk out;
};
const bead_far = 36;
const bead_near = 36 + 2 * (18 + 48);

const Code = struct { spv: []const u8, msl: []const u8 };
const mesh_vert: Code = .{ .spv = @embedFile("shaders/mesh.vert.spv"), .msl = @embedFile("shaders/mesh.vert.msl") };
const edge_vert: Code = .{ .spv = @embedFile("shaders/edge.vert.spv"), .msl = @embedFile("shaders/edge.vert.msl") };
const bead_vert: Code = .{ .spv = @embedFile("shaders/bead.vert.spv"), .msl = @embedFile("shaders/bead.vert.msl") };
const mesh_frag: Code = .{ .spv = @embedFile("shaders/mesh.frag.spv"), .msl = @embedFile("shaders/mesh.frag.msl") };

const colour_format = if (dvui.backend.kind == .sdl3) c3.SDL_GPU_TEXTUREFORMAT_R8G8B8A8_UNORM else 0;

const Uniforms = extern struct {
    clip: [16]f32,
    /// The lights fixed to the camera (`Camera.lights`), toward them.
    key: [4]f32,
    fill: [4]f32,
    head: [4]f32,
    shade: [4]f32,
};

const EdgeUniforms = extern struct {
    clip: [16]f32,
    /// Target width and height (pixels), half the line's width (pixels),
    /// its pull towards the viewer (depth).
    view: [4]f32,
    /// The direction the camera looks (into the scene).
    forward: [4]f32,
};

const BeadUniforms = extern struct {
    clip: [16]f32,
    key: [4]f32,
    fill: [4]f32,
    head: [4]f32,
    at: [4]f32,
    bead: [4]f32,
};

/// A vertex buffer and what is in it.
const Buffer = if (dvui.backend.kind != .sdl3) struct {} else struct {
    buf: ?*c3.SDL_GPUBuffer = null,
    cap: u32 = 0,
    count: u32 = 0,
    key: u64 = std.math.maxInt(u64),
};

/// What a view draws into, kept while its size holds.
/// (Only with SDL3: other backends, the GUI tests' among them, have no
/// SDL GPU types.)
const Target = if (dvui.backend.kind != .sdl3) struct {} else struct {
    w: u32 = 0,
    h: u32 = 0,
    colour: ?*c3.SDL_GPUTexture = null,
    msaa: ?*c3.SDL_GPUTexture = null,
    depth: ?*c3.SDL_GPUTexture = null,
    tex: ?*c3.SDL_Texture = null,
};

const max_targets = 16;

const State = if (dvui.backend.kind != .sdl3) struct {} else struct {
    dev: *c3.SDL_GPUDevice,
    pipeline: *c3.SDL_GPUGraphicsPipeline,
    edge_pipeline: *c3.SDL_GPUGraphicsPipeline,
    /// Translucent faces (the canvas's plane): blended over what is
    /// drawn, writing no depth.
    clear_pipeline: *c3.SDL_GPUGraphicsPipeline,
    bead_pipeline: *c3.SDL_GPUGraphicsPipeline,
    bead_indices: *c3.SDL_GPUBuffer,
    /// The beads held, and their colours.
    beads: [max_beads]Buffer = @splat(.{}),
    bead_colours: [max_beads]Buffer = @splat(.{}),
    /// What stands round the mesh: its faces, those from `props_clear` on
    /// translucent, and its lines.
    props: Buffer = .{},
    props_clear: u32 = 0,
    prop_lines: Buffer = .{},
    depth_format: c3.SDL_GPUTextureFormat,
    samples: c3.SDL_GPUSampleCount,
    vbuf: ?*c3.SDL_GPUBuffer = null,
    vcap: u32 = 0,
    vcount: u32 = 0,
    /// The vertices from here on are translucent, drawn after the rest.
    vclear: u32 = 0,
    ebuf: ?*c3.SDL_GPUBuffer = null,
    ecap: u32 = 0,
    ecount: u32 = 0,
    key: u64 = std.math.maxInt(u64),
    targets: [max_targets]Target = @splat(.{}),
};

var state: ?State = null;
/// Set up once and failed: the CPU draws 3D from then on.
var unusable = false;

fn shader(dev: *c3.SDL_GPUDevice, stage: c3.SDL_GPUShaderStage, uniforms: u32, src: Code) ?*c3.SDL_GPUShader {
    const formats = c3.SDL_GetGPUShaderFormats(dev);
    var info = std.mem.zeroes(c3.SDL_GPUShaderCreateInfo);
    info.stage = stage;
    info.num_uniform_buffers = uniforms;
    if (formats & c3.SDL_GPU_SHADERFORMAT_SPIRV != 0) {
        const code = src.spv;
        info.format = c3.SDL_GPU_SHADERFORMAT_SPIRV;
        info.code = code.ptr;
        info.code_size = code.len;
        info.entrypoint = "main";
    } else if (formats & c3.SDL_GPU_SHADERFORMAT_MSL != 0) {
        const code = src.msl;
        info.format = c3.SDL_GPU_SHADERFORMAT_MSL;
        info.code = code.ptr;
        info.code_size = code.len;
        info.entrypoint = "main0";
    } else return null;
    return c3.SDL_CreateGPUShader(dev, &info);
}

fn setup(dev: *c3.SDL_GPUDevice) ?State {
    const vs = shader(dev, c3.SDL_GPU_SHADERSTAGE_VERTEX, 1, mesh_vert) orelse return null;
    defer c3.SDL_ReleaseGPUShader(dev, vs);
    const es = shader(dev, c3.SDL_GPU_SHADERSTAGE_VERTEX, 1, edge_vert) orelse return null;
    defer c3.SDL_ReleaseGPUShader(dev, es);
    const fs = shader(dev, c3.SDL_GPU_SHADERSTAGE_FRAGMENT, 0, mesh_frag) orelse return null;
    defer c3.SDL_ReleaseGPUShader(dev, fs);
    const depth_format: c3.SDL_GPUTextureFormat = if (c3.SDL_GPUTextureSupportsFormat(dev, c3.SDL_GPU_TEXTUREFORMAT_D32_FLOAT, c3.SDL_GPU_TEXTURETYPE_2D, c3.SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET))
        c3.SDL_GPU_TEXTUREFORMAT_D32_FLOAT
    else
        c3.SDL_GPU_TEXTUREFORMAT_D16_UNORM;
    const samples: c3.SDL_GPUSampleCount = if (c3.SDL_GPUTextureSupportsSampleCount(dev, colour_format, c3.SDL_GPU_SAMPLECOUNT_4) and
        c3.SDL_GPUTextureSupportsSampleCount(dev, depth_format, c3.SDL_GPU_SAMPLECOUNT_4))
        c3.SDL_GPU_SAMPLECOUNT_4
    else
        c3.SDL_GPU_SAMPLECOUNT_1;

    var vb = std.mem.zeroes(c3.SDL_GPUVertexBufferDescription);
    vb.slot = 0;
    vb.pitch = @sizeOf(MeshVertex);
    vb.input_rate = c3.SDL_GPU_VERTEXINPUTRATE_VERTEX;
    const attrs = [_]c3.SDL_GPUVertexAttribute{
        .{ .location = 0, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(MeshVertex, "pos") },
        .{ .location = 1, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(MeshVertex, "normal") },
        .{ .location = 2, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, .offset = @offsetOf(MeshVertex, "colour") },
        .{ .location = 3, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, .offset = @offsetOf(MeshVertex, "look") },
    };
    var ct = std.mem.zeroes(c3.SDL_GPUColorTargetDescription);
    ct.format = colour_format;
    var pi = std.mem.zeroes(c3.SDL_GPUGraphicsPipelineCreateInfo);
    pi.vertex_shader = vs;
    pi.fragment_shader = fs;
    pi.vertex_input_state = .{ .vertex_buffer_descriptions = &vb, .num_vertex_buffers = 1, .vertex_attributes = &attrs, .num_vertex_attributes = attrs.len };
    pi.primitive_type = c3.SDL_GPU_PRIMITIVETYPE_TRIANGLELIST;
    pi.rasterizer_state.fill_mode = c3.SDL_GPU_FILLMODE_FILL;
    pi.rasterizer_state.cull_mode = c3.SDL_GPU_CULLMODE_NONE;
    pi.multisample_state.sample_count = samples;
    pi.depth_stencil_state.enable_depth_test = true;
    pi.depth_stencil_state.enable_depth_write = true;
    pi.depth_stencil_state.compare_op = c3.SDL_GPU_COMPAREOP_LESS_OR_EQUAL;
    // Faces pushed back in depth by their slope (a polygon offset), so an
    // edge line lying on them is never cut up by a neighbouring face that
    // slopes towards the viewer (a keycap's rounded rim beside its dish).
    pi.rasterizer_state.enable_depth_bias = true;
    pi.rasterizer_state.depth_bias_constant_factor = 1;
    pi.rasterizer_state.depth_bias_slope_factor = 2;
    pi.target_info = .{ .color_target_descriptions = &ct, .num_color_targets = 1, .depth_stencil_format = depth_format, .has_depth_stencil_target = true };
    const pipeline = c3.SDL_CreateGPUGraphicsPipeline(dev, &pi) orelse return null;

    var eb = vb;
    eb.pitch = @sizeOf(EdgeVertex);
    const eattrs = [_]c3.SDL_GPUVertexAttribute{
        .{ .location = 0, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(EdgeVertex, "p0") },
        .{ .location = 1, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(EdgeVertex, "p1") },
        .{ .location = 2, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2, .offset = @offsetOf(EdgeVertex, "corner") },
        .{ .location = 3, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, .offset = @offsetOf(EdgeVertex, "colour") },
        .{ .location = 4, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(EdgeVertex, "n0") },
        .{ .location = 5, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(EdgeVertex, "n1") },
        .{ .location = 6, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT, .offset = @offsetOf(EdgeVertex, "lift") },
    };
    var pe = pi;
    pe.vertex_shader = es;
    pe.vertex_input_state = .{ .vertex_buffer_descriptions = &eb, .num_vertex_buffers = 1, .vertex_attributes = &eattrs, .num_vertex_attributes = eattrs.len };
    pe.depth_stencil_state.enable_depth_write = false;
    pe.rasterizer_state.enable_depth_bias = false;
    const edge_pipeline = c3.SDL_CreateGPUGraphicsPipeline(dev, &pe) orelse {
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, pipeline);
        return null;
    };
    var pc = pi;
    var cct = ct;
    cct.blend_state = .{
        .enable_blend = true,
        .src_color_blendfactor = c3.SDL_GPU_BLENDFACTOR_ONE,
        .dst_color_blendfactor = c3.SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA,
        .color_blend_op = c3.SDL_GPU_BLENDOP_ADD,
        .src_alpha_blendfactor = c3.SDL_GPU_BLENDFACTOR_ONE,
        .dst_alpha_blendfactor = c3.SDL_GPU_BLENDFACTOR_ONE_MINUS_SRC_ALPHA,
        .alpha_blend_op = c3.SDL_GPU_BLENDOP_ADD,
    };
    pc.target_info.color_target_descriptions = &cct;
    pc.depth_stencil_state.enable_depth_write = false;
    const clear_pipeline = c3.SDL_CreateGPUGraphicsPipeline(dev, &pc) orelse {
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, pipeline);
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, edge_pipeline);
        return null;
    };
    const bead_pipeline = beadPipeline(dev, pi, fs) orelse {
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, pipeline);
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, edge_pipeline);
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, clear_pipeline);
        return null;
    };
    var indices: ?*c3.SDL_GPUBuffer = null;
    var icap: u32 = 0;
    if (!uploadTo(dev, c3.SDL_GPU_BUFFERUSAGE_INDEX, &indices, &icap, std.mem.sliceAsBytes(&bead_index))) {
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, pipeline);
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, edge_pipeline);
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, clear_pipeline);
        c3.SDL_ReleaseGPUGraphicsPipeline(dev, bead_pipeline);
        return null;
    }
    return .{ .dev = dev, .pipeline = pipeline, .edge_pipeline = edge_pipeline, .clear_pipeline = clear_pipeline, .bead_pipeline = bead_pipeline, .bead_indices = indices.?, .depth_format = depth_format, .samples = samples };
}

/// The pipeline beads are drawn by: `from`'s, a move an instance.
fn beadPipeline(dev: *c3.SDL_GPUDevice, from: c3.SDL_GPUGraphicsPipelineCreateInfo, fs: *c3.SDL_GPUShader) ?*c3.SDL_GPUGraphicsPipeline {
    const vs = shader(dev, c3.SDL_GPU_SHADERSTAGE_VERTEX, 1, bead_vert) orelse return null;
    defer c3.SDL_ReleaseGPUShader(dev, vs);
    var vb: [2]c3.SDL_GPUVertexBufferDescription = @splat(std.mem.zeroes(c3.SDL_GPUVertexBufferDescription));
    vb[0].slot = 0;
    vb[0].pitch = @sizeOf(Bead);
    vb[0].input_rate = c3.SDL_GPU_VERTEXINPUTRATE_INSTANCE;
    vb[1].slot = 1;
    vb[1].pitch = 4;
    vb[1].input_rate = c3.SDL_GPU_VERTEXINPUTRATE_INSTANCE;
    const attrs = [_]c3.SDL_GPUVertexAttribute{
        .{ .location = 0, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(Bead, "p0") },
        .{ .location = 1, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT3, .offset = @offsetOf(Bead, "p1") },
        .{ .location = 2, .buffer_slot = 0, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_FLOAT2, .offset = @offsetOf(Bead, "size") },
        .{ .location = 3, .buffer_slot = 1, .format = c3.SDL_GPU_VERTEXELEMENTFORMAT_UBYTE4_NORM, .offset = 0 },
    };
    var pi = from;
    pi.vertex_shader = vs;
    pi.fragment_shader = fs;
    pi.vertex_input_state = .{ .vertex_buffer_descriptions = &vb, .num_vertex_buffers = vb.len, .vertex_attributes = &attrs, .num_vertex_attributes = attrs.len };
    pi.rasterizer_state.enable_depth_bias = false;
    return c3.SDL_CreateGPUGraphicsPipeline(dev, &pi);
}

/// The GPU's state for 3D, made the first time it is asked for.
fn get() ?*State {
    if (dvui.backend.kind != .sdl3 or unusable) return null;
    if (state) |*s| return s;
    const dev = device() orelse {
        unusable = true;
        return null;
    };
    state = setup(dev) orelse {
        std.log.info("3D views: drawn on the CPU (no shaders for this GPU driver: {s})", .{c3.SDL_GetError()});
        unusable = true;
        return null;
    };
    return &state.?;
}

/// Whether 3D views draw on the GPU here.
pub fn meshesOnGpu() bool {
    return get() != null;
}

/// Whether the mesh held is the one with `key`.
pub fn meshUploaded(key: u64) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    return s.key == key;
}

/// Uploads `verts` (three per triangle) and `edges` (six per segment) as
/// the mesh to draw, unless the one held already has this `key`. The
/// vertices from `clear_from` on are translucent: drawn last, blended.
pub fn uploadMesh(key: u64, verts: []const MeshVertex, edges: []const EdgeVertex, clear_from: usize) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    if (s.key == key) return true;
    s.key = std.math.maxInt(u64);
    if (!upload(s, &s.vbuf, &s.vcap, std.mem.sliceAsBytes(verts))) return false;
    s.vcount = @intCast(verts.len);
    s.vclear = @intCast(@min(clear_from, verts.len));
    if (!upload(s, &s.ebuf, &s.ecap, std.mem.sliceAsBytes(edges))) return false;
    s.ecount = @intCast(edges.len);
    s.key = key;
    return true;
}

/// Whether set `set` holds the beads with `key`.
pub fn beadsHeld(set: usize, key: u64) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    return s.beads[set].key == key;
}

/// Whether set `set`'s colours are those with `key`.
pub fn beadColoursHeld(set: usize, key: u64) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    return s.bead_colours[set].key == key;
}

/// Set `set`'s beads, known by `key`.
pub fn uploadBeads(set: usize, key: u64, beads: []const Bead) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    return hold(s, &s.beads[set], key, beads.len, std.mem.sliceAsBytes(beads));
}

/// Its beads' colours, one each; one of no opacity is not drawn.
pub fn uploadBeadColours(set: usize, key: u64, colours: []const [4]u8) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    return hold(s, &s.bead_colours[set], key, colours.len, std.mem.sliceAsBytes(colours));
}

/// What stands round the mesh (a machine's bed, stock), unless what is held
/// has this `key`: faces, those from `clear_from` on translucent, and lines.
pub fn uploadProps(key: u64, verts: []const MeshVertex, lines: []const EdgeVertex, clear_from: usize) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    if (s.props.key == key) return true;
    s.props_clear = @intCast(@min(clear_from, verts.len));
    if (!hold(s, &s.prop_lines, key, lines.len, std.mem.sliceAsBytes(lines))) return false;
    return hold(s, &s.props, key, verts.len, std.mem.sliceAsBytes(verts));
}

fn hold(s: *State, b: *Buffer, key: u64, count: usize, data: []const u8) bool {
    b.key = std.math.maxInt(u64);
    b.count = 0;
    if (!upload(s, &b.buf, &b.cap, data)) return false;
    b.count = @intCast(count);
    b.key = key;
    return true;
}

/// `data` into vertex buffer `buf` (made or grown as needed).
fn upload(s: *State, buf: *?*c3.SDL_GPUBuffer, cap: *u32, data: []const u8) bool {
    return uploadTo(s.dev, c3.SDL_GPU_BUFFERUSAGE_VERTEX, buf, cap, data);
}

fn uploadTo(dev: *c3.SDL_GPUDevice, usage: c3.SDL_GPUBufferUsageFlags, buf: *?*c3.SDL_GPUBuffer, cap: *u32, data: []const u8) bool {
    const bytes: u32 = @intCast(data.len);
    if (bytes == 0) return true;
    if (buf.* == null or cap.* < bytes) {
        if (buf.*) |b| c3.SDL_ReleaseGPUBuffer(dev, b);
        buf.* = null;
        buf.* = c3.SDL_CreateGPUBuffer(dev, &.{ .usage = usage, .size = bytes, .props = 0 }) orelse return false;
        cap.* = bytes;
    }
    const tb = c3.SDL_CreateGPUTransferBuffer(dev, &.{ .usage = c3.SDL_GPU_TRANSFERBUFFERUSAGE_UPLOAD, .size = bytes, .props = 0 }) orelse return false;
    defer c3.SDL_ReleaseGPUTransferBuffer(dev, tb);
    const p: [*]u8 = @ptrCast(c3.SDL_MapGPUTransferBuffer(dev, tb, false) orelse return false);
    @memcpy(p[0..bytes], data);
    c3.SDL_UnmapGPUTransferBuffer(dev, tb);
    const cmd = c3.SDL_AcquireGPUCommandBuffer(dev) orelse return false;
    const cp = c3.SDL_BeginGPUCopyPass(cmd);
    c3.SDL_UploadToGPUBuffer(cp, &.{ .transfer_buffer = tb, .offset = 0 }, &.{ .buffer = buf.*, .offset = 0, .size = bytes }, false);
    c3.SDL_EndGPUCopyPass(cp);
    return c3.SDL_SubmitGPUCommandBuffer(cmd);
}

fn releaseTarget(s: *State, t: *Target) void {
    if (t.tex) |x| c3.SDL_DestroyTexture(x);
    if (t.colour) |x| c3.SDL_ReleaseGPUTexture(s.dev, x);
    if (t.msaa) |x| c3.SDL_ReleaseGPUTexture(s.dev, x);
    if (t.depth) |x| c3.SDL_ReleaseGPUTexture(s.dev, x);
    t.* = .{};
}

fn gpuTexture(s: *State, w: u32, h: u32, format: c3.SDL_GPUTextureFormat, usage: c3.SDL_GPUTextureUsageFlags, samples: c3.SDL_GPUSampleCount) ?*c3.SDL_GPUTexture {
    return c3.SDL_CreateGPUTexture(s.dev, &.{
        .type = c3.SDL_GPU_TEXTURETYPE_2D,
        .format = format,
        .usage = usage,
        .width = w,
        .height = h,
        .layer_count_or_depth = 1,
        .num_levels = 1,
        .sample_count = samples,
        .props = 0,
    });
}

fn targetFor(s: *State, slot: usize, w: u32, h: u32) ?*Target {
    const t = &s.targets[slot % max_targets];
    if (t.tex != null and t.w == w and t.h == h) return t;
    releaseTarget(s, t);
    t.w = w;
    t.h = h;
    t.colour = gpuTexture(s, w, h, colour_format, c3.SDL_GPU_TEXTUREUSAGE_SAMPLER | c3.SDL_GPU_TEXTUREUSAGE_COLOR_TARGET, c3.SDL_GPU_SAMPLECOUNT_1) orelse return null;
    if (s.samples != c3.SDL_GPU_SAMPLECOUNT_1)
        t.msaa = gpuTexture(s, w, h, colour_format, c3.SDL_GPU_TEXTUREUSAGE_COLOR_TARGET, s.samples) orelse return null;
    t.depth = gpuTexture(s, w, h, s.depth_format, c3.SDL_GPU_TEXTUREUSAGE_DEPTH_STENCIL_TARGET, s.samples) orelse return null;
    // The renderer shows Graven's texture as one of its own.
    const props = c3.SDL_CreateProperties();
    defer c3.SDL_DestroyProperties(props);
    _ = c3.SDL_SetPointerProperty(props, c3.SDL_PROP_TEXTURE_CREATE_GPU_TEXTURE_POINTER, t.colour);
    _ = c3.SDL_SetNumberProperty(props, c3.SDL_PROP_TEXTURE_CREATE_FORMAT_NUMBER, c3.SDL_PIXELFORMAT_ABGR8888);
    _ = c3.SDL_SetNumberProperty(props, c3.SDL_PROP_TEXTURE_CREATE_ACCESS_NUMBER, c3.SDL_TEXTUREACCESS_STATIC);
    _ = c3.SDL_SetNumberProperty(props, c3.SDL_PROP_TEXTURE_CREATE_WIDTH_NUMBER, w);
    _ = c3.SDL_SetNumberProperty(props, c3.SDL_PROP_TEXTURE_CREATE_HEIGHT_NUMBER, h);
    t.tex = c3.SDL_CreateTextureWithProperties(renderer().?, props) orelse return null;
    // Premultiplied, as everything DVUI draws.
    _ = c3.SDL_SetTextureBlendMode(t.tex, c3.SDL_ComposeCustomBlendMode(c3.SDL_BLENDFACTOR_ONE, c3.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c3.SDL_BLENDOPERATION_ADD, c3.SDL_BLENDFACTOR_ONE, c3.SDL_BLENDFACTOR_ONE_MINUS_SRC_ALPHA, c3.SDL_BLENDOPERATION_ADD));
    return t;
}

/// A view's camera: its axes (right, up, away from the viewer), the point
/// at the view's centre (mm), its scale (pixels per mm), and how far from
/// that point the mesh reaches (mm), for the depth range.
pub const Camera = struct {
    axes: [3][3]f64,
    target: [3]f64,
    ppm: f64,
    reach: f64,
    /// The lights, fixed to the camera, each toward it: key, fill and
    /// headlight (`shade` in main.zig weighs them, as the shader does).
    lights: [3][3]f64,
    /// Half a feature edge's width, pixels (0: none drawn).
    edge_half_px: f32 = 0,
    /// Where the camera looks, for silhouettes, when the axes are not
    /// the camera's own (heights scaled): else `axes[2]`.
    forward: ?[3]f64 = null,
};

/// Draws the uploaded mesh and `scene` as `cam` sees them into `area` (view `slot`'s own
/// texture). False: nothing drawn, and the CPU should draw it.
pub fn drawMesh(slot: usize, area: dvui.Rect.Physical, cam: Camera, scene: Scene) bool {
    if (dvui.backend.kind != .sdl3) return false;
    const s = get() orelse return false;
    const mesh = scene.mesh and s.vbuf != null and s.vcount > 0;
    const props = scene.props and s.props.key != std.math.maxInt(u64);
    if (!mesh and !props and scene.beads.len == 0) return s.vcount == 0 and s.key != std.math.maxInt(u64);
    const w: u32 = @intFromFloat(@max(1, @min(8192, @round(area.w))));
    const h: u32 = @intFromFloat(@max(1, @min(8192, @round(area.h))));
    const t = targetFor(s, slot, w, h) orelse {
        releaseTarget(s, &s.targets[slot % max_targets]);
        return false;
    };

    // Clip space: x and y as the CPU path places them, depth across the
    // mesh's reach (0 nearest), w 1 (a parallel projection).
    const ax = cam.axes;
    const sx = cam.ppm * 2 / @as(f64, @floatFromInt(w));
    const sy = cam.ppm * 2 / @as(f64, @floatFromInt(h));
    const sz = 0.5 / @max(cam.reach, 1e-3);
    const rows = [3][4]f64{
        .{ ax[0][0] * sx, ax[0][1] * sx, ax[0][2] * sx, -v3.dot(ax[0], cam.target) * sx },
        .{ ax[1][0] * sy, ax[1][1] * sy, ax[1][2] * sy, -v3.dot(ax[1], cam.target) * sy },
        .{ ax[2][0] * sz, ax[2][1] * sz, ax[2][2] * sz, 0.5 - v3.dot(ax[2], cam.target) * sz },
    };
    const l4 = struct {
        fn f(v: [3]f64) [4]f32 {
            return .{ @floatCast(v[0]), @floatCast(v[1]), @floatCast(v[2]), 0 };
        }
    }.f;
    var u: Uniforms = .{ .clip = undefined, .key = l4(cam.lights[0]), .fill = l4(cam.lights[1]), .head = l4(cam.lights[2]), .shade = .{ 1, scene.lift, 0, 0 } };
    // Column-major, as GLSL reads it.
    for (0..4) |col| {
        for (0..3) |row| u.clip[col * 4 + row] = @floatCast(rows[row][col]);
        u.clip[col * 4 + 3] = if (col == 3) 1 else 0;
    }

    const cmd = c3.SDL_AcquireGPUCommandBuffer(s.dev) orelse return false;
    var ct = std.mem.zeroes(c3.SDL_GPUColorTargetInfo);
    ct.clear_color = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    ct.load_op = c3.SDL_GPU_LOADOP_CLEAR;
    if (t.msaa) |m| {
        ct.texture = m;
        ct.resolve_texture = t.colour;
        ct.store_op = c3.SDL_GPU_STOREOP_RESOLVE;
    } else {
        ct.texture = t.colour;
        ct.store_op = c3.SDL_GPU_STOREOP_STORE;
    }
    var dt = std.mem.zeroes(c3.SDL_GPUDepthStencilTargetInfo);
    dt.texture = t.depth;
    dt.clear_depth = 1;
    dt.load_op = c3.SDL_GPU_LOADOP_CLEAR;
    dt.store_op = c3.SDL_GPU_STOREOP_DONT_CARE;
    dt.stencil_load_op = c3.SDL_GPU_LOADOP_DONT_CARE;
    dt.stencil_store_op = c3.SDL_GPU_STOREOP_DONT_CARE;
    const pass = c3.SDL_BeginGPURenderPass(cmd, &ct, 1, &dt) orelse {
        _ = c3.SDL_CancelGPUCommandBuffer(cmd);
        return false;
    };
    const Drawing = struct {
        pass: *c3.SDL_GPURenderPass,
        cmd: *c3.SDL_GPUCommandBuffer,

        /// Vertices `from` to `to` of `buf` by `pipeline`.
        fn draw(d: @This(), pipeline: *c3.SDL_GPUGraphicsPipeline, buf: ?*c3.SDL_GPUBuffer, from: u32, to: u32, uniforms: []const u8) void {
            if (buf == null or to <= from) return;
            c3.SDL_BindGPUGraphicsPipeline(d.pass, pipeline);
            c3.SDL_BindGPUVertexBuffers(d.pass, 0, &.{ .buffer = buf, .offset = 0 }, 1);
            c3.SDL_PushGPUVertexUniformData(d.cmd, 0, uniforms.ptr, @intCast(uniforms.len));
            c3.SDL_DrawGPUPrimitives(d.pass, to - from, 1, from, 0);
        }
    };
    const d: Drawing = .{ .pass = pass, .cmd = cmd };
    const lit = std.mem.asBytes(&u);
    if (mesh) d.draw(s.pipeline, s.vbuf, 0, s.vclear, lit);
    if (props) d.draw(s.pipeline, s.props.buf, 0, s.props_clear, lit);
    for (scene.beads) |b| {
        const held = s.beads[b.set];
        const colours = s.bead_colours[b.set];
        if (held.count == 0 or colours.count < held.count) continue;
        const bu: BeadUniforms = .{ .clip = u.clip, .key = u.key, .fill = u.fill, .head = u.head, .at = .{ b.at[0], b.at[1], b.at[2], 0 }, .bead = .{ @floatFromInt(b.last), b.along, b.least, 0 } };
        c3.SDL_BindGPUGraphicsPipeline(pass, s.bead_pipeline);
        c3.SDL_BindGPUVertexBuffers(pass, 0, &[_]c3.SDL_GPUBufferBinding{ .{ .buffer = held.buf, .offset = 0 }, .{ .buffer = colours.buf, .offset = 0 } }, 2);
        c3.SDL_BindGPUIndexBuffer(pass, &.{ .buffer = s.bead_indices, .offset = 0 }, c3.SDL_GPU_INDEXELEMENTSIZE_16BIT);
        c3.SDL_PushGPUVertexUniformData(cmd, 0, &bu, @sizeOf(BeadUniforms));
        for (b.runs) |run| {
            const to = @min(run[1], held.count);
            if (to > run[0]) c3.SDL_DrawGPUIndexedPrimitives(pass, if (b.near) bead_near else bead_far, to - run[0], 0, 0, run[0]);
        }
    }
    if (cam.edge_half_px > 0) {
        // Pulled forward by about a pixel's worth of depth, at least a
        // hundredth of a millimetre.
        const pull: f32 = @floatCast(sz * @max(0.01, 1.5 / cam.ppm));
        var eu: EdgeUniforms = .{ .clip = u.clip, .view = .{ @floatFromInt(w), @floatFromInt(h), cam.edge_half_px, pull }, .forward = l4(cam.forward orelse ax[2]) };
        eu.forward[3] = scene.lift;
        if (mesh) d.draw(s.edge_pipeline, s.ebuf, 0, s.ecount, std.mem.asBytes(&eu));
        // (A bed's lines less, not to come through a thin sheet on it.)
        eu.view[3] = @floatCast(sz * @max(0.01, 0.5 / cam.ppm));
        if (props) d.draw(s.edge_pipeline, s.prop_lines.buf, 0, s.prop_lines.count, std.mem.asBytes(&eu));
    }
    if (props) d.draw(s.clear_pipeline, s.props.buf, s.props_clear, s.props.count, lit);
    if (mesh) d.draw(s.clear_pipeline, s.vbuf, s.vclear, s.vcount, lit);
    c3.SDL_EndGPURenderPass(pass);
    if (!c3.SDL_SubmitGPUCommandBuffer(cmd)) return false;

    const tex: dvui.Texture = .{ .ptr = t.tex.?, .width = w, .height = h, .format = .rgba_32, .interpolation = .linear, .wrap_u = .clamp, .wrap_v = .clamp };
    dvui.renderTexture(tex, .{ .r = .{ .x = area.x, .y = area.y, .w = @floatFromInt(w), .h = @floatFromInt(h) }, .s = 1 }, .{}) catch return false;
    return true;
}
