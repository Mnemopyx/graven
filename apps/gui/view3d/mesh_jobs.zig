const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const manufacture = layout.model.manufacture;
const overhang = layout.overhang;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const app = @import("../main.zig");
const gen_objects = @import("../gen_objects.zig");
const plan_files = @import("../plan_files.zig");
const manufacture_view = @import("../manufacture_view.zig");
const placed_models = @import("../placed_models.zig");
const doc = @import("../doc.zig");
const curves = @import("../curves.zig");
const gpu = @import("../gpu.zig");
const faces = @import("faces.zig");
const beds_ = @import("../beds.zig");
const slots3d = @import("slots3d.zig");
const jobs = @import("graven_jobs");
const off_thread = @import("../off_thread.zig");
const laying = @import("../laying.zig");
const sequence = @import("../sequence.zig");

/// What a 3D mesh shows: a manufacturing plan's parts as it makes them,
/// or a canvas's panels in depth (their own design: `fab.depth`), the
/// space's ID (`.none`: a worksheet's panels).
pub const MeshSource = union(enum) {
    plan: ObjectId,
    /// A plan's parts after so many of its operations (`sequence.zig`).
    stage: struct { plan: ObjectId, done: u32 },
    space: ObjectId,

    pub fn eql(x: MeshSource, y: MeshSource) bool {
        return std.meta.eql(x, y);
    }
};

/// A built mesh, kept for its source: a few at once, so a canvas in depth
/// and a plan's 3D view side by side do not rebuild each other's.
const MeshSlot = struct {
    arena: ?std.heap.ArenaAllocator = null,
    src: ?MeshSource = null,
    mesh: occt3d.Mesh = .{},
    rev: u64 = std.math.maxInt(u64),
    gen: u64 = 0,
    ms: f64 = 0,
    failed: ?[]const u8 = null,
    /// What made each run of its triangles (`faces`).
    owners: []const faces.Owned = &.{},
    /// Where each 3D reference stands (`Frame`).
    frames: []const Frame = &.{},
    /// What a filament printer would lay on air, a plan's printed parts
    /// each (those with none too).
    hangs: []const Hangs = &.{},
    /// The beds pieces are laid out on (`addPieces`), and what of `hangs`
    /// is of each piece on them.
    plates: []const geom.Box = &.{},
    piece_hangs: []const PieceHang = &.{},
    /// The triangles of parts just cut, which come away from their sheet.
    lifted: []const [2]usize = &.{},
    /// How high each of a plan's parts and objects stands on its bed, mm.
    heights: []const Height = &.{},
    /// How close it is to what it is of, mm, and how close was last asked.
    tolerance: f64 = 0,
    asked: f64 = 0,
    /// When it was last asked for (`mesh_tick`): the oldest goes first.
    used: u64 = 0,

    fn clear(sl: *MeshSlot) void {
        sl.mesh.freeSolids();
        if (sl.arena) |*ar| ar.deinit();
        sl.* = .{};
    }
};

/// What a filament printer would lay on air making something of a plan's
/// (`layout.overhang`), as it stands on the bed.
pub const Hangs = struct {
    of: Of,
    /// Largest first; where they are in the view's mesh (a bed's piece's:
    /// in its own frame, as `produce.BedPiece` has it).
    places: []const overhang.Place,
    stands: layout.fab.Standing,
    /// Where it is on the canvas (the mesh's offset).
    at: [2]f64,
    /// Those of it the other way up, seen from above, mm²; null: not
    /// worked out, as there are none this way.
    other_area: ?f64 = null,
    /// What is found of each face and area finished otherwise than the rest
    /// (its finish's `spots`, in their order).
    found: []const layout.print_finish.Found = &.{},

    /// What is printed.
    pub const Of = union(enum) {
        /// A part, by its panel.
        part: ObjectId,
        /// A generated object.
        object: ObjectId,
        /// A 3D piece laid out on a bed, all its copies alike.
        piece: Piece,
    };

    pub const Piece = struct {
        /// The operation whose bed it is on.
        op: usize,
        /// Its first copy's name.
        name: []const u8,
        /// Its copies on the plates.
        tiles: []const layout.model.TileId,
    };

    /// Whether something of its finish has no effect.
    pub fn losesFinish(h: Hangs) bool {
        for (h.found) |f| if (f != .yes) return true;
        return false;
    }

    /// The part or generated object it is of.
    pub fn id(h: Hangs) ?ObjectId {
        return switch (h.of) {
            .part, .object => |x| x,
            .piece => null,
        };
    }

    /// How many places are printed on air, each copy's.
    pub fn count(h: Hangs) usize {
        return h.places.len * switch (h.of) {
            .part, .object => 1,
            .piece => |p| p.tiles.len,
        };
    }

    /// Those of one of them, mm².
    pub fn area(h: Hangs) f64 {
        var sum: f64 = 0;
        for (h.places) |p| sum += p.area;
        return sum;
    }

    /// Whether it is worth turning over: less than half is left hanging.
    pub fn betterOver(h: Hangs) bool {
        return if (h.other_area) |o| o < 0.5 * h.area() else false;
    }

    /// Place `p`'s box on the panel or object, as designed.
    pub fn designBox(h: Hangs, p: overhang.Place) geom.Box {
        const m = h.stands.map();
        return geom.Box.empty
            .addPoint(m.apply(.{ .x = p.box.x0 - h.at[0], .y = p.box.y0 - h.at[1] }))
            .addPoint(m.apply(.{ .x = p.box.x1 - h.at[0], .y = p.box.y1 - h.at[1] }));
    }
};

/// A piece on a bed that would partly be printed on air: which of the
/// slot's `hangs`, and where its own frame stands.
pub const PieceHang = struct { hangs: usize, at: [2]f64, turn: f64 };

var mesh_slots: [4]MeshSlot = @splat(.{});

/// Parts' solids kept between 3D builds by their operations' input hashes
/// (zparades' block cache, stage 3 of the action-program save, 2026-12-16):
/// an edit rebuilds only the parts whose operations it changes, and undo
/// or a second view of the same parts takes them from here.
pub var part_results: occt3d.ResultCache = .{ .gpa = std.heap.c_allocator };

var mesh_tick: u64 = 0;

/// The slot holding source `src`'s mesh, if one does.
fn meshSlotOf(src: MeshSource) ?*MeshSlot {
    for (&mesh_slots) |*sl| if (sl.src) |have| if (have.eql(src)) return sl;
    return null;
}

/// Whether source `src`'s mesh is being built now.
pub fn meshBuilding(src: MeshSource) bool {
    return if (building) |b| b.src.eql(src) else false;
}

/// Whether any is.
pub fn anyBuilding() bool {
    return building != null;
}

/// At the end, before the host it works on.
pub fn deinit() void {
    if (lane) |*l| l.deinit();
    lane = null;
    building = null;
    for (&mesh_slots) |*sl| sl.clear();
}

/// What the open document's plan `id` would print on air, as last worked
/// out (`Hangs`); null: not yet.
pub fn planHangs(id: ObjectId) ?[]const Hangs {
    const sl = meshSlotOf(.{ .plan = id }) orelse return null;
    return if (sl.gen == doc.doc_generation and sl.failed == null) sl.hangs else null;
}

const Height = struct { id: ObjectId, high: f64 };

/// How high part or object `id` of the open document's plan `plan` stands on
/// its bed, mm, as last built; null: not yet.
pub fn planHeight(plan: ObjectId, id: ObjectId) ?f64 {
    const sl = meshSlotOf(.{ .plan = plan }) orelse return null;
    if (sl.gen != doc.doc_generation or sl.failed != null) return null;
    for (sl.heights) |h| if (h.id == id) return h.high;
    return null;
}

/// The height of each part and object of `mesh`, its foot on the bed.
fn heightsOf(a: std.mem.Allocator, mesh: occt3d.Mesh, owners: []const faces.Owned) ![]const Height {
    var out: std.ArrayList(Height) = .empty;
    for (owners) |o| {
        const id = switch (o.owner) {
            .panel, .generated => |x| x,
            else => continue,
        };
        var high: f64 = 0;
        for (mesh.tris[o.tris[0]..o.tris[1]]) |t| for (t) |i| {
            high = @max(high, mesh.pos[i][2]);
        };
        for (out.items) |*h| {
            if (h.id == id) {
                h.high = @max(h.high, high);
                break;
            }
        } else try out.append(a, .{ .id = id, .high = high });
    }
    return out.items;
}

/// Once a frame: a plan with overhangs or a lost finish flagged is worked out again when the
/// document changes, in view or not, so a flag goes when it is mended.
pub fn watchHangs() void {
    const m = &doc.state.model;
    for (&mesh_slots) |*sl| {
        const src = sl.src orelse continue;
        if (src != .plan or sl.gen != doc.doc_generation or sl.rev == m.revision) continue;
        const flagged = for (sl.hangs) |h| {
            if (h.places.len > 0 or h.losesFinish()) break true;
        } else false;
        if (!flagged) continue;
        const k = m.planIndex(src.plan) orelse continue;
        _ = sourceMesh(src, m.plans.items[k].tolerance, null);
        return;
    }
}

/// A part as a plan makes it, standing as it is printed (`fab.Standing`).
pub const Made = struct {
    body: layout.fab.Body,
    stands: layout.fab.Standing,
    /// What a filament printer lays of it, and by which settings: the same
    /// body when nothing else works on it. Null: none does.
    printed: ?struct { body: ?layout.fab.Body, limits: overhang.Limits, found: []const layout.print_finish.Found },
};

/// Panel `pi` as plan `plan` makes it (`fab.madeBy`), or as its operations
/// `done` have by then (null: all; what is printed of it is then not said).
pub fn planPart(a: std.mem.Allocator, m: *const layout.model.Model, placed: *const layout.place.Placed, face_table: []const *layout.Face, plan: manufacture.Plan, done: ?[]const bool, pi: usize) !Made {
    const fab = layout.fab;
    const id = m.panels.items[pi].id;
    const on = try layout.produce.printing(a, m, plan, id);
    const stands: fab.Standing = if (on) |ops| try fab.standing(a, m, plan, ops, pi, placed, face_table) else .as_designed;
    const steps = try layout.produce.pcbLook(a, m, plan, pi, placed, try layout.sheet_cut.madeBy(a, m, plan, done, pi, placed, face_table));
    const rounds = fab.madeRounds(a, m, plan, done, pi) catch &.{};
    const body = try fab.body(a, try stands.steps(a, steps), try stands.rounds(a, rounds));
    const ops = (if (done == null) on else null) orelse return .{ .body = body, .stands = stands, .printed = null };
    // Another machine's work on it (an engraving, say) comes after.
    var others = false;
    var limits: ?overhang.Limits = null;
    for (plan.operations, ops) |op, prints| {
        if (prints) {
            if (limits == null) limits = limitsOf(m, op);
        } else for (op.targets) |t| if (layout.model.refId(t.panel) == id) {
            others = true;
        };
    }
    const own = if (others) try fab.body(a, try stands.steps(a, try fab.madeBy(a, m, plan, ops, pi, placed, face_table)), try stands.rounds(a, try fab.madeRounds(a, m, plan, ops, pi))) else null;
    const finish: manufacture.PrintFinish = if (plan.part(id)) |pt| pt.finish else .{};
    return .{
        .body = body,
        .stands = stands,
        .printed = .{
            .body = own,
            .limits = limits orelse .{},
            // (As its file has it, `produce.printOf`.)
            .found = if (finish.spots.len > 0) (try layout.print_finish.ofPart(a, m, pi, finish, (own orelse body).slabs, placed.map, stands)).found else &.{},
        },
    };
}

/// The settings of filament printing `op` that say what holds.
fn limitsOf(m: *const layout.model.Model, op: manufacture.Operation) ?overhang.Limits {
    const pr = m.profileById(layout.model.refId(op.process)) orelse return null;
    const f = if (pr.params == .fdm) pr.params.fdm else return null;
    const mm = layout.model.measure.mmOf;
    return .{
        .steepest = layout.model.measure.degOf(f.steepest_overhang),
        .bridge = mm(f.longest_bridge),
        .line_width = mm(f.line_width),
        .layer = mm(f.layer_height),
        .first_layer = mm(f.first_layer),
    };
}

/// A 3D view's mesh built, a job on a lane (`lib/jobs`): from the canvas's
/// layout as shown, held (`layout.laid.Laid.hold`), each part's steps and
/// slabs, OCCT's sweeping and meshing, then the 3D references and
/// generated objects among them.
const Build = struct {
    /// The names, paths and meshes below.
    arena: std.heap.ArenaAllocator,
    src: MeshSource,
    rev: u64,
    gen: u64,
    /// The plan's tolerance: OCCT's mesh deflection.
    tolerance: f64,
    laid: *layout.laid.Laid,
    /// The files of the document's 3D references, by index.
    refs: []const plan_files.Ref,
    /// Generated objects' meshes (made on the GUI's thread, where their
    /// extensions run), each moved to where it stands.
    extras: []const Extra = &.{},
    /// What they and the placed 3D models cover.
    around: geom.Box = .empty,
    /// How far a plan's parts are moved to stand on their beds, and where
    /// each of its operations' plates start (`manufacture_view.platesAt`).
    beds: beds_.Beds = .{},
    plates_at: []const ?Plates = &.{},
    /// The sheets a stage's parts are cut from.
    sheets: []const sequence.Sheet = &.{},

    const Plates = struct { at: geom.Point, step: f64 };

    const Extra = struct {
        mesh: occt3d.Mesh,
        at: [2]f32,
        owner: faces.Owner,
        /// Where a plan prints it: by which settings, on which side.
        printed: ?struct { limits: overhang.Limits, bed: manufacture.BedSide, finish: manufacture.PrintFinish } = null,
    };

    pub const name = "3D view";

    pub const Result = struct {
        arena: std.heap.ArenaAllocator,
        src: MeshSource,
        rev: u64,
        gen: u64,
        mesh: occt3d.Mesh = .{},
        /// What made each run of `mesh`'s triangles.
        owners: std.ArrayList(faces.Owned) = .empty,
        frames: std.ArrayList(Frame) = .empty,
        hangs: std.ArrayList(Hangs) = .empty,
        plates: std.ArrayList(geom.Box) = .empty,
        piece_hangs: std.ArrayList(PieceHang) = .empty,
        lifted: std.ArrayList([2]usize) = .empty,
        heights: []const Height = &.{},
        tolerance: f64,
        failed: ?[]const u8 = null,
        ms: f64 = 0,

        /// The triangles from `from` on, made from `owner`, recorded.
        fn owned(r: *Result, owner: faces.Owner, from: usize, by_normal: bool) !void {
            if (r.mesh.tris.len > from) try r.owners.append(r.arena.allocator(), .{ .owner = owner, .tris = .{ from, r.mesh.tris.len }, .by_normal = by_normal });
        }
    };

    pub fn run(w: *Build, t: *jobs.Task) !Result {
        var r: Result = .{ .arena = .init(std.heap.c_allocator), .src = w.src, .rev = w.rev, .gen = w.gen, .tolerance = w.tolerance };
        errdefer drop(&r);
        var clock = Clock.start();
        w.build(t, &r) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.OutOfMemory => r.failed = "out of memory",
            // (`failed` says why.)
            error.Occt => {},
            else => r.failed = "its fonts could not be read",
        };
        r.ms = clock.lap();
        return r;
    }

    fn build(w: *Build, t: *jobs.Task, r: *Result) !void {
        const a = r.arena.allocator();
        // What only the build needs.
        var scratch: std.heap.ArenaAllocator = .init(std.heap.c_allocator);
        defer scratch.deinit();
        try t.at("copying the fonts");
        const face_table = try w.laid.ownFaces(t.host.gpa);
        defer layout.laid.freeFaces(t.host.gpa, face_table);
        var g: Gather = .{ .s = scratch.allocator(), .a = a, .m = &w.laid.model, .laid = w.laid, .face_table = face_table, .refs = w.refs, .tolerance = w.tolerance, .beds = w.beds };
        var plane: ?[2][2]f64 = null;
        const m = g.m;
        switch (w.src) {
            .plan => |id| if (m.planIndex(id)) |pk| {
                const plan = m.plans.items[pk].*;
                for (plan.parts) |pt| {
                    try t.at("working out what a plan makes of a part");
                    const pi = m.panelIndex(layout.model.refId(pt.panel)) orelse continue;
                    try g.panel(pi, planPart(g.s, m, g.placed(pi), face_table, plan, null, pi) catch continue);
                }
            },
            .stage => |st| if (m.planIndex(st.plan)) |pk| try w.stage(t, &g, m.plans.items[pk].*, st.done),
            .space => |sid| {
                // Every panel in the space (a shape not promoted is a
                // container only: it has no depth), and the plane under them.
                var b = w.around;
                for (m.panels.items, 0..) |pn, pi| {
                    if (layout.model.refId(pn.space) != sid) continue;
                    b = b.join(m.faceBox(pi));
                    if (!pn.part.on) continue;
                    try t.at("working out a panel's depth");
                    const steps = layout.fab.depth(g.s, m, pi, g.placed(pi), face_table) catch continue;
                    const exact = layout.fab.body(g.s, steps, layout.fab.rounds(g.s, pn.part.fab) catch &.{}) catch continue;
                    try g.panel(pi, .{ .body = exact, .stands = .as_designed, .printed = null });
                }
                // Its placed 3D models, standing on its plane.
                if (m.spaceIndex(sid)) |si| for (m.spaces.items[si].models.items) |pm| {
                    const ri = m.reference3dIndex(layout.model.refId(pm.reference)) orelse continue;
                    const at = m.posOf(pm);
                    try g.instance(ri, .{ .model = pm.id }, .{ at.x, at.y, 0 }, layout.model.measure.degOf(pm.turn), &.{});
                };
                if (b.isEmpty()) b = .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 100 };
                const pad = 0.15 * @max(b.width(), b.height()) + 5;
                plane = .{ .{ b.x0 - pad, b.y0 - pad }, .{ b.x1 + pad, b.y1 + pad } };
            },
        }
        for (g.parts.items) |pt| {
            try t.at("sweeping and meshing a part");
            const from = r.mesh.tris.len;
            occt3d.meshBody(std.heap.c_allocator, a, pt.body, pt.offset, w.tolerance, &part_results, .{ .ctx = t, .asked = jobs.Task.hook }, &r.mesh) catch |err| {
                if (err == error.Occt) r.failed = a.dupe(u8, occt3d.lastError()) catch "OCCT failed";
                return err;
            };
            try r.owned(pt.owner, from, false);
            if (pt.lifted) try r.lifted.append(a, .{ from, r.mesh.tris.len });
            if (pt.hangs) |h| try w.partHangs(t, r, pt.owner.panel, h, pt.offset, from);
        }
        try t.at("placing the 3D references");
        const refs_from = r.mesh.tris.len;
        try placeInstances(a, g.instances.items, w.tolerance, t, r);
        // (What stands on a part goes with it.)
        if (r.lifted.items.len > 0 and r.mesh.tris.len > refs_from) try r.lifted.append(a, .{ refs_from, r.mesh.tris.len });
        try t.at("placing the generated objects");
        for (w.extras) |ex| {
            const from = r.mesh.tris.len;
            const p = ex.printed orelse {
                try appendMesh(a, ex.mesh, ex.at, &r.mesh);
                try r.owned(ex.owner, from, false);
                continue;
            };
            const stands: layout.fab.Standing = .ofMesh(ex.mesh.pos, p.bed);
            var stood = ex.mesh;
            stood.pos = try stands.points(g.s, ex.mesh.pos);
            // (Colours of its own by name: a cut plane slices it as a part,
            // not as the canvas's object, `app.isGenerated`.)
            const colour = try g.s.alloc(layout.model.FabColour, ex.mesh.colour.len);
            for (colour, ex.mesh.colour, 0..) |*d, c, i| {
                d.* = c;
                d.name = if (i > 0 and ex.mesh.colour[i - 1].name.ptr == c.name.ptr) colour[i - 1].name else try a.dupe(u8, c.name);
            }
            stood.colour = colour;
            try appendMesh(a, stood, ex.at, &r.mesh);
            try r.owned(ex.owner, from, false);
            try findHangs(t, r, .{ .object = ex.owner.generated }, .{ .pos = r.mesh.pos, .tris = r.mesh.tris[from..] }, p.limits, stands, .{ ex.at[0], ex.at[1] });
            if (p.finish.spots.len > 0) r.hangs.items[r.hangs.items.len - 1].found = try a.dupe(layout.print_finish.Found, (try layout.print_finish.ofMesh(g.s, p.finish, stood.pos, stood.tris, stands)).found);
        }
        const whose: ?ObjectId = switch (w.src) {
            .plan => |id| id,
            .stage => |st| st.plan,
            .space => null,
        };
        if (whose) |id| if (m.planIndex(id)) |pk| {
            const n = m.plans.items[pk].operations.len;
            for (0..if (w.src == .stage) @min(w.src.stage.done, n) else n) |k| try w.bedHangs(t, r, &g, m.plans.items[pk].*, k);
        };
        if (whose != null) r.heights = try heightsOf(a, r.mesh, r.owners.items);
        if (plane) |pl| {
            const from = r.mesh.tris.len;
            try addPlane(a, pl, &r.mesh);
            try r.owned(.plane, from, false);
        }
    }

    /// Plan `plan`'s parts once `done` of its operations are: those cut from
    /// sheets in them until they are, and coming away as they are.
    fn stage(w: *Build, t: *jobs.Task, g: *Gather, plan: manufacture.Plan, done: usize) !void {
        const m = g.m;
        const mask = try g.s.alloc(bool, plan.operations.len);
        for (mask, 0..) |*x, k| x.* = k < done;
        for (plan.parts) |pt| {
            try t.at("working out what a plan makes of a part");
            const id = layout.model.refId(pt.panel);
            const pi = m.panelIndex(id) orelse continue;
            const cut = layout.sheet_cut.cutBy(m, plan, id);
            if (cut) |c| if (done <= c.op) continue;
            const made = planPart(g.s, m, g.placed(pi), g.face_table, plan, mask, pi) catch continue;
            if (made.body.slabs.len == 0) continue;
            const from = g.parts.items.len;
            try g.panel(pi, made);
            if (cut) |c| if (c.op + 1 == done) for (g.parts.items[from..]) |*x| {
                x.lifted = true;
            };
        }
        for (w.sheets) |sh| {
            if (done > sh.op + 1) continue;
            try t.at("working out the sheet parts are cut from");
            const before = try g.s.dupe(bool, mask);
            before[sh.op] = false;
            var parts: std.ArrayList(layout.sheet_cut.Part) = .empty;
            for (sh.parts) |id| {
                const pi = m.panelIndex(id) orelse continue;
                const at = m.posOf(m.panels.items[pi].*);
                const by = g.beds.by(id);
                try parts.append(g.s, .{
                    .at = .{ .x = at.x + by.x, .y = at.y + by.y },
                    .cut = layout.sheet_cut.cutSteps(g.s, m, plan, layout.sheet_cut.cutBy(m, plan, id) orelse continue, pi, g.placed(pi), g.face_table) catch continue,
                    .before = layout.fab.madeBy(g.s, m, plan, before, pi, g.placed(pi), g.face_table) catch continue,
                });
            }
            const steps = layout.sheet_cut.sheet(g.s, sh.box, parts.items, done == sh.op + 1) catch continue;
            if (steps.len == 0) continue;
            const body = layout.fab.body(g.s, steps, &.{}) catch continue;
            try g.parts.append(g.s, .{ .body = try g.simple(body), .offset = .{ 0, 0 }, .owner = .{ .sheet = sh.op } });
        }
    }

    /// Finds what would be printed on air of part `panel`: the triangles of
    /// `r`'s mesh from `from` on, or `h.body` meshed by itself.
    fn partHangs(w: *Build, t: *jobs.Task, r: *Result, panel: ObjectId, h: Gather.Printed, at: [2]f64, from: usize) !void {
        var scratch: std.heap.ArenaAllocator = .init(std.heap.c_allocator);
        defer scratch.deinit();
        const s = scratch.allocator();
        var mesh: geom.TriMesh = .{ .pos = r.mesh.pos, .tris = r.mesh.tris[from..] };
        if (h.body) |b| {
            var own: occt3d.Mesh = .{};
            defer own.freeSolids();
            occt3d.meshBody(std.heap.c_allocator, s, b, at, w.tolerance, &part_results, .{ .ctx = t, .asked = jobs.Task.hook }, &own) catch |err| switch (err) {
                // (The view shows the part; only this is not known.)
                error.Occt => return,
                else => return err,
            };
            mesh = .{ .pos = own.pos, .tris = own.tris };
        }
        try findHangs(t, r, .{ .part = panel }, mesh, h.limits, h.stands, at);
        r.hangs.items[r.hangs.items.len - 1].found = try r.arena.allocator().dupe(layout.print_finish.Found, h.found);
    }

    /// The same of the 3D pieces operation `k` of `plan` lays out on its
    /// bed: once for each shape, however many copies there are.
    fn bedHangs(w: *Build, t: *jobs.Task, r: *Result, g: *Gather, plan: manufacture.Plan, k: usize) !void {
        const limits = limitsOf(g.m, plan.operations[k]) orelse return;
        if (plan.operations[k].bed == null) return;
        const a = r.arena.allocator();
        const refs = try g.s.alloc(?layout.threemf.Mesh, w.refs.len);
        for (w.refs, refs) |ref, *o| {
            try t.at("reading a 3D reference");
            o.* = meshOf3mf(ref, w.tolerance);
        }
        try t.at("laying pieces out on a bed");
        const bed = (layout.produce.bedOfOp(g.s, g.m, plan, k, g.laid.placed.items, refs) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory else return) orelse return;
        // By their shape, in the order first laid.
        var shapes: std.AutoArrayHashMapUnmanaged(u64, struct { piece: usize, tiles: std.ArrayList(layout.model.TileId) = .empty }) = .empty;
        for (bed.plates) |pl| for (pl.spots) |sp| {
            const pc = bed.pieces[sp.item];
            var h: std.hash.Wyhash = .init(0);
            for (pc.parts) |p| {
                // (To a micrometre: copies cut from tiles in different places
                // differ in their last digits.)
                for (p.mesh.vertices) |v| for (v) |c| h.update(std.mem.asBytes(&@as(i64, @round(c * 1000))));
                h.update(std.mem.sliceAsBytes(p.mesh.triangles));
            }
            const got = try shapes.getOrPut(g.s, h.final());
            if (!got.found_existing) got.value_ptr.* = .{ .piece = sp.item };
            try got.value_ptr.tiles.append(a, pc.tile);
        };
        try addPieces(w, r, bed, k);
        for (shapes.values()) |s| {
            const pc = bed.pieces[s.piece];
            var pos: std.ArrayList([3]f32) = .empty;
            var tris: std.ArrayList([3]u32) = .empty;
            for (pc.parts) |p| {
                const base: u32 = @intCast(pos.items.len);
                for (p.mesh.vertices) |v| try pos.append(g.s, .{ @floatCast(v[0]), @floatCast(v[1]), @floatCast(v[2]) });
                // (Some files wind their faces the other way round.)
                const inside_out = layout.threemf.volume(p.mesh) < 0;
                for (p.mesh.triangles) |q| try tris.append(g.s, if (inside_out) .{ base + q[0], base + q[2], base + q[1] } else .{ base + q[0], base + q[1], base + q[2] });
            }
            try findHangs(t, r, .{ .piece = .{ .op = k, .name = try a.dupe(u8, pc.name), .tiles = s.tiles.items } }, .{ .pos = pos.items, .tris = tris.items }, limits, .as_designed, .{ 0, 0 });
            // (Each copy's place on its plate.)
            const n = r.hangs.items.len - 1;
            if (r.hangs.items[n].places.len == 0) continue;
            const from = if (k < w.plates_at.len) w.plates_at[k] orelse continue else continue;
            for (bed.plates, 0..) |pl, i| for (pl.spots) |sp| if (std.mem.indexOfScalar(ObjectId, s.tiles.items, bed.pieces[sp.item].tile) != null)
                try r.piece_hangs.append(a, .{ .hangs = n, .at = spotAt(from, i, bed.pieces[sp.item], sp), .turn = std.math.degreesToRadians(sp.turn) });
        }
    }

    /// Where a piece's own frame is on plate `i`.
    fn spotAt(from: Plates, i: usize, pc: layout.produce.BedPiece, sp: layout.bed.Spot) [2]f64 {
        return .{ from.at.x + @as(f64, @floatFromInt(i)) * from.step + sp.box.x0 + (if (sp.turn != 0) pc.h else 0), from.at.y + sp.box.y0 };
    }

    /// Operation `k`'s pieces where its plates have them, and the plates.
    fn addPieces(w: *Build, r: *Result, bed: layout.produce.Bed, k: usize) !void {
        const from = if (k < w.plates_at.len) w.plates_at[k] orelse return else return;
        const a = r.arena.allocator();
        var pos: std.ArrayList([3]f32) = .empty;
        var tris: std.ArrayList([3]u32) = .empty;
        var colour: std.ArrayList(layout.model.FabColour) = .empty;
        try pos.appendSlice(a, r.mesh.pos);
        try tris.appendSlice(a, r.mesh.tris);
        try colour.appendSlice(a, r.mesh.colour);
        for (bed.plates, 0..) |pl, i| {
            const x = from.at.x + @as(f64, @floatFromInt(i)) * from.step;
            try r.plates.append(a, .{ .x0 = x, .y0 = from.at.y, .x1 = x + bed.settings.w, .y1 = from.at.y + bed.settings.d });
            for (pl.spots) |sp| {
                const pc = bed.pieces[sp.item];
                const at = spotAt(from, i, pc, sp);
                const c = @cos(std.math.degreesToRadians(sp.turn));
                const s = @sin(std.math.degreesToRadians(sp.turn));
                const first = tris.items.len;
                for (pc.parts) |p| {
                    const col: layout.model.FabColour = .{ .name = "Piece", .color = p.color };
                    const inside_out = layout.threemf.volume(p.mesh) < 0;
                    // (Corners of its own for each face: the file's are shared
                    // round its edges, which would be shaded as if round.)
                    for (p.mesh.triangles) |t| {
                        const base: u32 = @intCast(pos.items.len);
                        for (if (inside_out) [3]u32{ t[0], t[2], t[1] } else t) |vi| {
                            const v = p.mesh.vertices[vi];
                            try pos.append(a, .{ @floatCast(at[0] + c * v[0] - s * v[1]), @floatCast(at[1] + s * v[0] + c * v[1]), @floatCast(v[2]) });
                        }
                        try tris.append(a, .{ base, base + 1, base + 2 });
                        try colour.append(a, col);
                    }
                }
                try r.owners.append(a, .{ .owner = .{ .piece = pc.tile }, .tris = .{ first, tris.items.len }, .by_normal = true });
            }
        }
        r.mesh.pos = pos.items;
        r.mesh.tris = tris.items;
        r.mesh.colour = colour.items;
    }

    /// What would be printed on air of `mesh`, standing as it is printed.
    fn findHangs(t: *jobs.Task, r: *Result, of: Hangs.Of, mesh: geom.TriMesh, limits: overhang.Limits, stands: layout.fab.Standing, at: [2]f64) !void {
        try t.at("looking for overhangs");
        const a = r.arena.allocator();
        var scratch: std.heap.ArenaAllocator = .init(std.heap.c_allocator);
        defer scratch.deinit();
        const s = scratch.allocator();
        const stop: layout.place.Stop = .{ .ctx = t, .asked = jobs.Task.hook };
        const places = try overhang.find(std.heap.c_allocator, a, mesh, limits, stop);
        var other: ?f64 = null;
        // (A piece is laid out as its file has it: there is no turning it.)
        if (places.len > 0 and of != .piece) {
            // The other way up: turned about an axis across it.
            const pos = try s.dupe([3]f32, mesh.pos);
            for (pos) |*p| p.* = .{ -p[0], p[1], -p[2] };
            var sum: f64 = 0;
            for (try overhang.find(std.heap.c_allocator, s, .{ .pos = pos, .tris = mesh.tris }, limits, stop)) |p| sum += p.area;
            other = sum;
        }
        try r.hangs.append(a, .{ .of = of, .places = places, .stands = stands, .at = at, .other_area = other });
    }

    pub fn deinit(w: *Build) void {
        w.laid.release();
        w.arena.deinit();
    }

    pub fn drop(r: *Result) void {
        r.mesh.freeSolids();
        r.arena.deinit();
    }
};

/// The parts and 3D references of a build, gathered from the layout: in
/// `s` what goes when it is built, in `a` the names the mesh keeps.
const Gather = struct {
    s: std.mem.Allocator,
    a: std.mem.Allocator,
    m: *const layout.model.Model,
    laid: *const layout.laid.Laid,
    face_table: []const *layout.Face,
    refs: []const plan_files.Ref,
    tolerance: f64,
    beds: beds_.Beds,
    parts: std.ArrayList(struct { body: layout.fab.Body, offset: [2]f64, owner: faces.Owner, hangs: ?Printed = null, lifted: bool = false }) = .empty,
    instances: std.ArrayList(RefInstance) = .empty,

    /// What to look over for overhangs of a part.
    const Printed = struct { body: ?layout.fab.Body, limits: overhang.Limits, stands: layout.fab.Standing, found: []const layout.print_finish.Found };

    fn placed(g: *const Gather, pi: usize) *const layout.place.Placed {
        return &g.laid.placed.items[g.m.parentSlot(.{ .panel = pi })];
    }

    fn colour(g: *Gather, c: layout.model.FabColour) !layout.model.FabColour {
        var own = c;
        own.name = try g.a.dupe(u8, c.name);
        return own;
    }

    /// `exact` for viewing: each region simplified to the tolerance, shared
    /// edges alike (geom.simplify); OCCT then sweeps and meshes far fewer
    /// edges. Not the body where edges are rounded or a hole's cones are cut
    /// (the colour they are of, `layout.fab.bodyColour`): a fillet runs along
    /// exact curves, and along a chain of short chords it is slow and
    /// fragile; a cone ends where its hole's wall is.
    fn simple(g: *Gather, exact: layout.fab.Body) !layout.fab.Body {
        const body: ?[]const u8 = if (exact.rounds.len + exact.cones.len > 0) layout.fab.bodyColour(exact.slabs) else null;
        const slabs = try g.s.alloc(layout.fab.Slab, exact.slabs.len);
        for (exact.slabs, slabs) |sl, *d| {
            const regs = try g.s.alloc(layout.fab.Region, sl.regions.len);
            for (sl.regions, regs) |r, *dr| {
                const keep = if (body) |bn| std.mem.eql(u8, bn, r.colour.name) else false;
                dr.* = .{ .colour = try g.colour(r.colour), .outline = if (keep) r.outline else geom.simplify.outline(g.s, r.outline, g.tolerance) catch r.outline };
            }
            d.* = .{ .z0 = sl.z0, .z1 = sl.z1, .regions = regs };
        }
        return .{ .slabs = slabs, .cones = exact.cones, .rounds = exact.rounds };
    }

    /// Panel `pi`, as `made`, simplified for viewing, with the 3D
    /// references its tiles carry.
    fn panel(g: *Gather, pi: usize, made: Made) !void {
        var top: f64 = 0;
        for (made.body.slabs) |sl| top = @max(top, sl.z1);
        const pn = g.m.panels.items[pi].*;
        const by = g.beds.by(pn.id);
        const o: geom.Point = .{ .x = g.m.posOf(pn).x + by.x, .y = g.m.posOf(pn).y + by.y };
        try g.parts.append(g.s, .{ .body = try g.simple(made.body), .offset = .{ o.x, o.y }, .owner = .{ .panel = pn.id }, .hangs = if (made.printed) |p| .{ .body = p.body, .limits = p.limits, .stands = made.stands, .found = p.found } else null });
        // Lying on its top, it carries nothing there.
        if (made.stands.over) return;
        // Its tiles' (their prototypes' solids for their sizes), each
        // centred on its tile's body, standing on the panel.
        const pl = g.placed(pi);
        for (pl.tiles) |pt| {
            if (pt.spacer or pt.grid != null) continue;
            const tile = g.m.tiles.items[g.m.tileIndex(pt.id) orelse continue].*;
            if (tile.removed) continue;
            const proto = g.m.prototypes.items[g.m.protoIndex(tile.protoId()) orelse continue].*;
            const so = proto.solidFor(tile.w, tile.h) orelse continue;
            const ri = g.m.reference3dIndex(layout.model.refId(so.reference)) orelse continue;
            const b = pt.body;
            const decals = slots3d.tileDecals(g.s, g.m, pl, pt, proto, so, g.face_table, @min(0.01, g.tolerance)) catch &.{};
            try g.instance(ri, .{ .reference = .{ .reference = g.m.references3d.items[ri].id, .tile = tile.id } }, .{ o.x + (b.x0 + b.x1) / 2, o.y + (b.y0 + b.y1) / 2, top }, so.turn + pt.turned(), decals);
        }
    }

    fn instance(g: *Gather, ri: usize, owner: faces.Owner, at: [3]f64, turn: f64, decals: []const slots3d.Decal) !void {
        const ref = g.m.references3d.items[ri].*;
        const f = g.refs[ri];
        try g.instances.append(g.s, .{
            .path = f.path,
            .up = f.up,
            .scale = f.scale,
            .colour = try g.colour(.{ .name = ref.name, .color = ref.colour }),
            .owner = owner,
            .x = at[0],
            .y = at[1],
            .z = at[2],
            .turn = turn,
            .decals = decals,
        });
    }
};

var lane: ?jobs.Lane(Build) = null;
/// The one under way: one at a time, a newer one starts when it is done.
var building: ?struct { src: MeshSource, gen: u64, rev: u64, finer: bool } = null;

/// Where a 3D reference stands in a view: its own frame (its footprint's
/// centre, its foot) at `at`, turned `turn` degrees about the vertical.
pub const Frame = struct {
    owner: faces.Owner,
    /// Its own frame's axes and origin in the view's.
    place: layout.model.Transform3,

    const mm = layout.units.mm;

    /// At `at`, turned `turn` degrees counter-clockwise from above.
    pub fn of(owner: faces.Owner, at: [3]f64, turn: f64) Frame {
        var t = layout.model.Transform3.rotate(.{ .z = 1 }, .of(turn, layout.units.deg)).?;
        t.at = .of(at, mm);
        return .{ .owner = owner, .place = t };
    }

    /// Point `p` of the view, in the reference's own frame.
    pub fn fromView(f: Frame, p: [3]f64) [3]f64 {
        return f.place.inverse().?.apply(.of(p, mm)).in(mm);
    }

    /// Reference plane `p` (in the reference's frame) in the view's.
    pub fn planeToView(f: Frame, p: layout.model.RefPlane) layout.model.RefPlane {
        var q = p;
        q.place = f.place.mul(p.place);
        return q;
    }

    pub fn planeFromView(f: Frame, p: layout.model.RefPlane) layout.model.RefPlane {
        var q = p;
        q.place = f.place.inverse().?.mul(p.place);
        return q;
    }
};

/// A 3D reference shown in a 3D view: its file (as found), its up axis
/// and colour, and where it stands: centred on (x, y), its foot at z,
/// turned `turn` degrees about the vertical.
const RefInstance = struct {
    path: []const u8,
    up: layout.model.Up3d,
    /// Millimetres per file unit (STL and 3MF; STEP says its own).
    scale: f64 = 1,
    colour: layout.model.FabColour,
    /// What it is in the view: the reference, on its tile.
    owner: faces.Owner,
    x: f64,
    y: f64,
    z: f64,
    turn: f64,
    /// Its tile's tracks set on its planes, to project onto it.
    decals: []const slots3d.Decal = &.{},
};

/// 3D reference files read and meshed, by path, in Graven's axes (z up),
/// kept while the app runs: only the build in the background touches it
/// (one at a time). A file that could not be read is kept as null.
var ref_meshes: std.StringHashMapUnmanaged(?occt3d.RefMesh) = .empty;

var ref_arena: std.heap.ArenaAllocator = .init(std.heap.c_allocator);

/// Held while `ref_meshes` is read or grown: the build in the background
/// and a bed's layout (plan 9) both read references.
pub var ref_lock: std.atomic.Mutex = .unlocked;

/// Files that could not be read in the last build, for the view to say.
var ref_missing: std.atomic.Value(usize) = .init(0);

/// Reference file `path`'s mesh, z up (read and meshed the first time).
pub fn refMesh(path: []const u8, up: layout.model.Up3d, scale: f64, tolerance: f64) ?occt3d.RefMesh {
    const a = ref_arena.allocator();
    var kb: [1100]u8 = undefined;
    const key = std.fmt.bufPrint(&kb, "{s}|{d}|{s}|{d}", .{ @tagName(up), scale, path, tolerance }) catch return null;
    if (ref_meshes.get(key)) |got| return got;
    const k = a.dupe(u8, key) catch return null;
    var got: ?occt3d.RefMesh = meshFile(a, path, scale, tolerance);
    if (got) |*rm| {
        // Into Graven's axes: the file's up axis made z.
        const pos = a.dupe([3]f32, rm.pos) catch return null;
        for (pos) |*p| {
            const q = p.*; // a copy: the result aliases p
            p.* = switch (up) {
                .z => q,
                .y => .{ q[0], -q[2], q[1] },
                .x => .{ q[1], q[2], q[0] },
            };
        }
        rm.pos = pos;
    }
    ref_meshes.put(a, k, got) catch return null;
    return got;
}

/// `refMesh` as a 3MF's mesh, on any thread, for a bed that prints it; what
/// is returned is kept to the end.
pub fn meshOf3mf(r: plan_files.Ref, tolerance: f64) ?layout.threemf.Mesh {
    while (!ref_lock.tryLock()) std.atomic.spinLoopHint();
    defer ref_lock.unlock();
    const got = refMesh(r.path, r.up, r.scale, tolerance) orelse return null;
    const a = ref_arena.allocator();
    const kept = ref_3mf.getOrPut(a, got.pos.ptr) catch return null;
    if (!kept.found_existing) {
        const vs = a.alloc([3]f64, got.pos.len) catch {
            _ = ref_3mf.remove(got.pos.ptr);
            return null;
        };
        for (vs, got.pos) |*d, q| d.* = .{ q[0], q[1], q[2] };
        kept.value_ptr.* = vs;
    }
    return .{ .vertices = kept.value_ptr.*, .triangles = got.tris };
}

/// `refMesh`es' vertices as 3MF takes them.
var ref_3mf: std.AutoHashMapUnmanaged([*]const [3]f32, []const [3]f64) = .empty;

/// A reference file read as a mesh: STEP through OCCT, STL and 3MF by
/// Graven's own readers (`layout.meshfile`), their numbers times `scale`.
fn meshFile(a: std.mem.Allocator, path: []const u8, scale: f64, tolerance: f64) ?occt3d.RefMesh {
    const kind = layout.meshfile.kindOf(path) orelse return occt3d.meshStep(a, path, tolerance) catch null;
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, a, .limited(1 << 30)) catch return null;
    const m = layout.meshfile.read(a, kind, bytes) catch return null;
    const pos = a.alloc([3]f32, m.pos.len) catch return null;
    const s: f32 = @floatCast(scale);
    for (pos, m.pos) |*d, p| d.* = .{ p[0] * s, p[1] * s, p[2] * s };
    // Edges: none drawn for a mesh (its triangles have no feature edges).
    return .{ .pos = pos, .tris = m.tris };
}

/// `instances` meshed (each file once) and appended to `r`'s, in `a`.
fn placeInstances(a: std.mem.Allocator, instances: []const RefInstance, tolerance: f64, t: *jobs.Task, r: *Build.Result) !void {
    const into = &r.mesh;
    if (instances.len == 0) return;
    var pos: std.ArrayList([3]f32) = .empty;
    var tris: std.ArrayList([3]u32) = .empty;
    var colour: std.ArrayList(layout.model.FabColour) = .empty;
    var edges: std.ArrayList([2]u32) = .empty;
    try pos.appendSlice(a, into.pos);
    try tris.appendSlice(a, into.tris);
    try colour.appendSlice(a, into.colour);
    try edges.appendSlice(a, into.edges);
    var missing: usize = 0;
    for (instances) |in| {
        try t.check();
        while (!ref_lock.tryLock()) std.atomic.spinLoopHint();
        const rm_got = refMesh(in.path, in.up, in.scale, tolerance);
        ref_lock.unlock();
        const rm = rm_got orelse {
            missing += 1;
            continue;
        };
        if (rm.pos.len == 0) continue;
        // Its footprint's centre and its foot.
        var lo: [3]f32 = rm.pos[0];
        var hi: [3]f32 = rm.pos[0];
        for (rm.pos) |p| for (0..3) |k| {
            lo[k] = @min(lo[k], p[k]);
            hi[k] = @max(hi[k], p[k]);
        };
        const cx = (lo[0] + hi[0]) / 2;
        const cy = (lo[1] + hi[1]) / 2;
        const turn = std.math.degreesToRadians(in.turn);
        const ct: f32 = @floatCast(@cos(turn));
        const st: f32 = @floatCast(@sin(turn));
        const base: u32 = @intCast(pos.items.len);
        for (rm.pos) |p| {
            const dx = p[0] - cx;
            const dy = p[1] - cy;
            try pos.append(a, .{ @as(f32, @floatCast(in.x)) + dx * ct - dy * st, @as(f32, @floatCast(in.y)) + dx * st + dy * ct, @as(f32, @floatCast(in.z)) + p[2] - lo[2] });
        }
        const from = tris.items.len;
        for (rm.tris) |tr| {
            try tris.append(a, .{ base + tr[0], base + tr[1], base + tr[2] });
            try colour.append(a, in.colour);
        }
        const frame: Frame = .of(in.owner, .{ in.x, in.y, in.z }, in.turn);
        try r.frames.append(a, frame);
        // Its tile's tracks projected onto it (`slots3d`), in its own
        // frame, then placed as it is.
        if (in.decals.len > 0) {
            const local = try a.alloc([3]f64, rm.pos.len);
            for (rm.pos, local) |p, *l| l.* = .{ p[0] - cx, p[1] - cy, p[2] - lo[2] };
            var dp: std.ArrayList([3]f64) = .empty;
            var dt: std.ArrayList([3]u32) = .empty;
            var dc: std.ArrayList(layout.model.FabColour) = .empty;
            try slots3d.drape(a, local, rm.tris, in.decals, &dp, &dt, &dc);
            const dbase: u32 = @intCast(pos.items.len);
            const place = frame.place.numbers(layout.units.mm);
            for (dp.items) |p| {
                var v = place[9..12].*;
                for (&v, 0..) |*c, k| c.* += place[k] * p[0] + place[3 + k] * p[1] + place[6 + k] * p[2];
                try pos.append(a, .{ @floatCast(v[0]), @floatCast(v[1]), @floatCast(v[2]) });
            }
            for (dt.items, dc.items) |tr, c| {
                try tris.append(a, .{ dbase + tr[0], dbase + tr[1], dbase + tr[2] });
                try colour.append(a, c);
            }
        }
        // A mesh file's vertices are shared across its faces.
        if (tris.items.len > from) try r.owners.append(a, .{ .owner = in.owner, .tris = .{ from, tris.items.len }, .by_normal = layout.meshfile.kindOf(in.path) != null });
        for (rm.edges) |e| try edges.append(a, .{ base + e[0], base + e[1] });
    }
    ref_missing.store(missing, .release);
    into.* = .{ .pos = pos.items, .tris = tris.items, .colour = colour.items, .edges = edges.items, .skipped = into.skipped, .unrounded = into.unrounded, .solids = into.solids };
}

/// Reference file `path` as Graven finds it: relative to the document's
/// folder (the example's, for an example), else as it is.
/// The file 3D reference `ref` is read from: its STEP bytes, when a
/// self-contained part carries them, written once into the cache
/// (`<cache>/parts3d/<sha256>.step`, made again whenever it is missing);
/// else its path, as `refPath` finds it.
pub fn refFile(a: std.mem.Allocator, ref: layout.model.Reference3d) []const u8 {
    if (ref.data.len == 0) return refPath(a, ref.path);
    var hb: [64]u8 = undefined;
    const sha: []const u8 = if (ref.sha256.len == 64) ref.sha256 else blk: {
        hb = layout.linked.sha256Hex(ref.data);
        break :blk &hb;
    };
    const cache = platform.appDir(a, .cache) catch return refPath(a, ref.path);
    const dir = std.fs.path.join(a, &.{ cache, "parts3d" }) catch return refPath(a, ref.path);
    const ext = if (layout.meshfile.kindOf(ref.path) != null) std.fs.path.extension(ref.path) else ".step";
    const name = std.fmt.allocPrint(a, "{s}{s}", .{ sha, ext }) catch return refPath(a, ref.path);
    const file = std.fs.path.join(a, &.{ dir, name }) catch return refPath(a, ref.path);
    std.Io.Dir.cwd().access(dvui.io, file, .{}) catch {
        std.Io.Dir.cwd().createDirPath(dvui.io, dir) catch return refPath(a, ref.path);
        if (!app.writeWhole(file, ref.data)) return refPath(a, ref.path);
    };
    return file;
}

pub fn refPath(a: std.mem.Allocator, path: []const u8) []const u8 {
    if (std.fs.path.isAbsolute(path)) return path;
    const doc_path = doc.fonts_from orelse doc.file_path orelse return path;
    const dir = std.fs.path.dirname(doc_path) orelse return path;
    return std.fs.path.join(a, &.{ dir, path }) catch path;
}

/// Whether any of panel `pi`'s tiles carries a 3D reference.
pub fn panelCarriesSolids(pi: usize) bool {
    const m = &doc.state.model;
    const placed = app.placedOf(.{ .panel = pi }) orelse return false;
    for (placed.tiles) |pt| {
        const ti = m.tileIndex(pt.id) orelse continue;
        const t = m.tiles.items[ti].*;
        const pk = m.protoIndex(t.protoId()) orelse continue;
        if (m.prototypes.items[pk].solidFor(t.w, t.h) != null) return true;
    }
    return false;
}

pub const Clock = struct {
    last: i128,
    fn now() i128 {
        return platform.monotonicNs();
    }
    pub fn start() Clock {
        return .{ .last = now() };
    }
    pub fn lap(cl: *Clock) f64 {
        const t = now();
        defer cl.last = t;
        return @as(f64, @floatFromInt(t - cl.last)) / 1e6;
    }
};

/// Takes up a finished build, if there is one, into its source's slot, else
/// the one asked for longest ago.
fn collect() void {
    const l = if (lane) |*l| l else return;
    // (Another document's: not wanted.)
    if (building) |b| if (b.gen != doc.doc_generation) {
        l.cancel();
        building = null;
    };
    const d = l.take() orelse return;
    building = null;
    const r = d.result catch return;
    const sl = meshSlotOf(r.src) orelse blk: {
        var old = &mesh_slots[0];
        for (&mesh_slots) |*x| if (x.src == null or (old.src != null and x.used < old.used)) {
            old = x;
        };
        break :blk old;
    };
    const used = if (sl.src != null and sl.src.?.eql(r.src)) sl.used else mesh_tick;
    const asked = if (sl.src != null and sl.src.?.eql(r.src)) sl.asked else r.tolerance;
    sl.clear();
    sl.* = .{ .arena = r.arena, .src = r.src, .mesh = r.mesh, .rev = r.rev, .gen = r.gen, .tolerance = r.tolerance, .asked = asked, .ms = r.ms, .failed = r.failed, .used = used, .owners = r.owners.items, .frames = r.frames.items, .hangs = r.hangs.items, .plates = r.plates.items, .piece_hangs = r.piece_hangs.items, .lifted = r.lifted.items, .heights = r.heights };
    if (r.src == .plan) app.refreshProblems();
}

/// Source `src`'s mesh as last built for this document (failed or not),
/// built again, in the background, when the document has changed since:
/// the last one stands meanwhile, so the view does not blink as the
/// document is edited. Null before the first is built (see
/// `meshBuilding`). `tolerance`: how far it may be from the exact surface,
/// mm; nearer where `ppm`, the pixels a millimetre is drawn as, shows more
/// than that (null: no view asks, and what it was last drawn at holds). Seen
/// from nearer it is made finer, in the background too.
pub fn sourceMesh(src: MeshSource, tolerance: f64, ppm: ?f64) ?*const MeshSlot {
    const m = &doc.state.model;
    collect();
    mesh_tick += 1;
    const slot = meshSlotOf(src);
    var want = if (ppm) |p| stepFor(tolerance, p) else tolerance;
    var finer = false;
    if (slot) |sl| {
        sl.used = mesh_tick;
        if (ppm != null) sl.asked = want else want = @min(want, if (sl.asked > 0) sl.asked else want);
        if (sl.gen == doc.doc_generation and sl.rev == m.revision) {
            // As close as its size allows, a step at a time.
            var tris = sl.mesh.tris.len;
            var got = sl.tolerance;
            while (got > want * 1.001 and tris <= mostTris() / 4) : (tris *= 4) got /= 4;
            if (sl.failed != null or got >= sl.tolerance) return sl;
            want = got;
            finer = true;
        }
    }
    // One build at a time: a newer one starts when it is done. One only to
    // look closer gives way to an edit.
    if (building) |b| if (b.finer and b.rev != m.revision) {
        if (lane) |*l| l.cancel();
        building = null;
    };
    if (building == null and laying.current()) start(src, want, finer) catch |err| std.log.warn("3D view not built: {s}", .{@errorName(err)});
    const got = meshSlotOf(src) orelse return null;
    return if (got.gen == doc.doc_generation) got else null;
}

/// A mesh is not made finer past this many triangles: curved both ways it
/// has four times as many each time its error is quartered. (Fewer without
/// the GPU, where each frame sorts them.)
fn mostTris() usize {
    return if (gpu.meshesOnGpu()) 1_000_000 else 250_000;
}

/// The largest of `tolerance`, a quarter of it, a quarter of that … that no
/// one can tell from the exact surface at `ppm` pixels a millimetre.
fn stepFor(tolerance: f64, ppm: f64) f64 {
    const need = curves.at(ppm);
    var t = tolerance;
    while (t > need and t > 1e-5) t /= 4;
    return t;
}

/// Starts building source `src`'s mesh in the background.
fn start(src: MeshSource, tolerance: f64, finer: bool) !void {
    const m = &doc.state.model;
    var arena: std.heap.ArenaAllocator = .init(std.heap.c_allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    var extras: std.ArrayList(Build.Extra) = .empty;
    var around: geom.Box = .empty;
    var beds: beds_.Beds = .{};
    var plates_at: std.ArrayList(?Build.Plates) = .empty;
    var sheets: []const sequence.Sheet = &.{};
    const whose: ?ObjectId = switch (src) {
        .plan => |id| id,
        .stage => |st| st.plan,
        .space => null,
    };
    if (whose) |id| if (m.planIndex(id)) |k| {
        if (src == .stage) sheets = try sequence.sheets(a, m.plans.items[k].*);
        const plan = m.plans.items[k].*;
        beds = beds_.of(plan);
        beds = .{ .moved = try a.dupe(@TypeOf(beds.moved[0]), beds.moved) };
        for (0..plan.operations.len) |i| try plates_at.append(a, if (manufacture_view.platesAt(plan, i)) |p| .{ .at = p.at, .step = p.step } else null);
    };
    switch (src) {
        .plan, .stage => if (m.planIndex(whose.?)) |k| for (m.plans.items[k].operations, 0..) |op, i| {
            if (src == .stage and i >= src.stage.done) break;
            const limits = limitsOf(m, op) orelse continue;
            for (op.objects) |o| {
                const g = m.generatedPtr(layout.model.refId(o.object)) orelse continue;
                const gc = gen_objects.genCache(g.*) orelse continue;
                var own: occt3d.Mesh = .{};
                try appendMesh(a, gc.mesh, .{ 0, 0 }, &own);
                const by = beds.by(g.id);
                try extras.append(a, .{ .mesh = own, .at = .{ @floatCast(g.at.x + by.x), @floatCast(g.at.y + by.y) }, .owner = .{ .generated = g.id }, .printed = .{ .limits = limits, .bed = o.bed, .finish = try o.finish.dupe(a) } });
            }
        },
        .space => |sid| if (m.spaceIndex(sid)) |si| {
            const sp = m.spaces.items[si];
            for (sp.generated.items) |g| {
                const gc = gen_objects.genCache(g.*) orelse continue;
                // (Its own copy: the object may be made again meanwhile.)
                var own: occt3d.Mesh = .{};
                try appendMesh(a, gc.mesh, .{ 0, 0 }, &own);
                try extras.append(a, .{ .mesh = own, .at = .{ @floatCast(g.at.x), @floatCast(g.at.y) }, .owner = .{ .generated = g.id } });
                around = around.join(.{ .x0 = g.at.x + gc.box.x0, .y0 = g.at.y + gc.box.y0, .x1 = g.at.x + gc.box.x1, .y1 = g.at.y + gc.box.y1 });
            }
            for (sp.models.items) |pm| {
                const cur = placed_models.current(pm.*);
                if (cur.foot[0] > 0) around = around.join(cur.bounds(m.posOf(cur)));
            }
        },
    }
    const refs = try manufacture_view.bedRefs(a);
    if (lane == null) lane = .init(off_thread.host());
    // (All of it the lane's from here on, whether or not it can be posted.)
    const work: Build = .{ .arena = arena, .src = src, .rev = m.revision, .gen = doc.doc_generation, .tolerance = tolerance, .laid = doc.state.laid.?.hold(), .refs = refs, .extras = extras.items, .around = around, .beds = beds, .plates_at = plates_at.items, .sheets = sheets };
    arena = .init(std.heap.c_allocator);
    _ = try lane.?.post(work);
    building = .{ .src = src, .gen = doc.doc_generation, .rev = m.revision, .finer = finer };
}

/// Mesh `ms` moved by `at` (x, y) and appended to `into`, in `a`.
pub fn appendMesh(a: std.mem.Allocator, ms: occt3d.Mesh, at: [2]f32, into: *occt3d.Mesh) !void {
    const base: u32 = @intCast(into.pos.len);
    const pos = try a.alloc([3]f32, into.pos.len + ms.pos.len);
    @memcpy(pos[0..into.pos.len], into.pos);
    for (pos[into.pos.len..], ms.pos) |*d, p| d.* = .{ p[0] + at[0], p[1] + at[1], p[2] };
    const tris = try a.alloc([3]u32, into.tris.len + ms.tris.len);
    @memcpy(tris[0..into.tris.len], into.tris);
    for (tris[into.tris.len..], ms.tris) |*d, t| d.* = .{ t[0] + base, t[1] + base, t[2] + base };
    const colour = try a.alloc(layout.model.FabColour, into.colour.len + ms.colour.len);
    @memcpy(colour[0..into.colour.len], into.colour);
    @memcpy(colour[into.colour.len..], ms.colour);
    const edges = try a.alloc([2]u32, into.edges.len + ms.edges.len);
    @memcpy(edges[0..into.edges.len], into.edges);
    for (edges[into.edges.len..], ms.edges) |*d, e| d.* = .{ e[0] + base, e[1] + base };
    into.* = .{ .pos = pos, .tris = tris, .colour = colour, .edges = edges, .skipped = into.skipped, .unrounded = into.unrounded, .solids = into.solids };
}

/// The canvas's plane, the corners `pl`, just under the parts' feet,
/// appended to `into` (two triangles, no edges).
fn addPlane(a: std.mem.Allocator, pl: [2][2]f64, into: *occt3d.Mesh) !void {
    const z: f32 = -0.02;
    const x0: f32 = @floatCast(pl[0][0]);
    const y0: f32 = @floatCast(pl[0][1]);
    const x1: f32 = @floatCast(pl[1][0]);
    const y1: f32 = @floatCast(pl[1][1]);
    const base: u32 = @intCast(into.pos.len);
    const pos = try std.mem.concat(a, [3]f32, &.{ into.pos, &.{ .{ x0, y0, z }, .{ x1, y0, z }, .{ x1, y1, z }, .{ x0, y1, z } } });
    const tris = try std.mem.concat(a, [3]u32, &.{ into.tris, &.{ .{ base, base + 1, base + 2 }, .{ base, base + 2, base + 3 } } });
    const colour = try std.mem.concat(a, layout.model.FabColour, &.{ into.colour, &.{ canvas_plane, canvas_plane } });
    into.* = .{ .pos = pos, .tris = tris, .colour = colour, .edges = into.edges, .skipped = into.skipped, .unrounded = into.unrounded, .solids = into.solids };
}

const canvas_plane: layout.model.FabColour = .{ .name = "Canvas", .color = .{ .r = 0xc9, .g = 0xcc, .b = 0xcf } };

/// The plane's opacity in 3D: translucent, so an object's underside
/// shows through it from below (the owner, 2026-12-07).
pub const plane_alpha: u8 = 110;

/// Whether a face's colour is the canvas's plane's (`addPlane`).
pub fn isPlane(c: layout.model.FabColour) bool {
    return c.name.ptr == canvas_plane.name.ptr;
}

/// The OCCT mesh's deflection for a canvas in depth, mm.
pub const depth_tolerance = 0.05;
