//! The document on the reactive model (gom4z's `react`; Mnemopyx,
//! 2026-12-26: "Most model content must become reactive to be able to
//! propagate data to dependencies and signal UI update").
//!
//! Everything in the document with an ID has a `Part`: an object of the
//! Graven Object Model standing for it. What it is, is `$state` (`own`, a
//! digest of its content, `members`, of what it holds, and `placed`, of
//! how it was laid out); what it refers to are references to other parts.
//! Two steps carry a change on:
//!
//! - `part.stamp`: the turn it, or the whole of something it refers to,
//!   last changed. A tile's moves when its prototype's track does.
//! - `part.whole`: the turn it or anything it holds last changed. A
//!   space's moves with whatever is in it.
//!
//! The effect `part.signal` is what a view hears: the parts whose stamp or
//! place moved, once each (`take`). A result worked out from a part is good
//! while its `stampOf` (`wholeOf`) stays the same.
//!
//! The parts are beside the document, not in it, and known by ID: an
//! action, an undo, or a tool's preview put in the document's place
//! (another copy, every object of it elsewhere in memory) are taken in the
//! same way, by `sync`, once however much changed. It finds what changed
//! by looking at all of it, so nothing that changes a document can forget
//! to say so. Never saved, never undone.
//!
//! On one thread at a time, as any gom4z context.

const std = @import("std");
const Allocator = std.mem.Allocator;
const gom = @import("gom4z");
const model = @import("model.zig");
const space_list = @import("space_list.zig");
const place = @import("place.zig");
const Model = model.Model;
const ObjectId = model.ObjectId;
const Obj = gom.Obj;
const TypeId = gom.TypeId;
const Registry = gom.Registry;

/// What stands for one thing with an ID. Derived: never saved.
pub const Part = struct {
    pub const _class = .{};
    pub const _fields = .{ .type = .unsaved, .own = .unsaved, .members = .unsaved, .placed = .unsaved, .stamp = .unsaved, .whole = .unsaved, .from = .unsaved, .holds = .unsaved, .layer = .unsaved };
    pub const _react = .{ .state = .{ "own", "members", "placed", "stamp", "whole" } };
    id: ObjectId = .none,
    /// The place in the registry of the type of what it stands for.
    type: u32 = 0,
    /// Its content, name and position, as a digest: not what it holds that
    /// is a part too.
    own: u64 = 0,
    /// Which parts it holds, and their order.
    members: u64 = 0,
    /// How it was last laid out (0: it is not).
    placed: u64 = 0,
    stamp: u64 = 0,
    whole: u64 = 0,
    /// What it is drawn from: a style, a prototype, a sketch.
    from: []gom.Ref(Part) = &.{},
    /// What is in it.
    holds: []gom.Ref(Part) = &.{},
    /// The layer it is on.
    layer: gom.Ref(Part) = .{},
};

/// A thing as laid out: its digest, by ID (`drawnOf`).
pub const Drawn = struct {
    id: ObjectId,
    look: u64,
    /// A piece of a run (`pieceId`), not a thing of the document's.
    piece: bool = false,
};

// Elements: what is drawn by itself but is no object of the document's (a
// sheet's cell, a sketch's curve, a run's piece on one line). Each is known
// by an ID made from its owner's and what tells it from the owner's others,
// and is signalled as a part is. An owner's are looked at only when it
// changed.

fn elementId(owner: ObjectId, what: u64, by: [2]u128) ObjectId {
    const x = .{ @backingInt(owner), by[0], by[1] };
    var out: [2]u64 = undefined;
    for (&out, 0..) |*o, k| {
        var h: std.hash.Wyhash = .init(what * 2 + k);
        hashOf(&h, x);
        o.* = h.final();
    }
    return @fromBackingInt(@intCast(@as(u128, @bitCast(out)) | 1));
}

/// The cell in row and column `row`, `col` (by their IDs, `trackAt`) of a
/// sheet.
pub fn cellId(sheet: ObjectId, row: ObjectId, col: ObjectId) ObjectId {
    return elementId(sheet, 1, .{ @backingInt(row), @backingInt(col) });
}

/// A sketch's geometry `g`.
pub fn curveId(sketch: ObjectId, g: usize) ObjectId {
    return elementId(sketch, 2, .{ g, 0 });
}

/// A sketch's constraint: by what it holds, as its place in the list moves.
pub fn constraintId(sketch: ObjectId, c: model.sketch_.Constraint) ObjectId {
    var h: std.hash.Wyhash = .init(0);
    hashOf(&h, valueless(c).kind);
    return elementId(sketch, 3, .{ h.final(), 0 });
}

/// The `n`th piece of run `item` in the parent (panel or space) `parent`.
pub fn pieceId(item: ObjectId, parent: ObjectId, n: usize) ObjectId {
    return elementId(item, 4, .{ @backingInt(parent), n });
}

/// Counts the pieces of runs as the labels of one parent are gone through.
pub const Pieces = struct {
    parent: ObjectId,
    item: ObjectId = .none,
    n: usize = 0,

    pub fn of(m: *const Model, p: model.Parent) Pieces {
        return .{ .parent = switch (p) {
            .space => |i| m.spaces.items[i].id,
            .panel => |i| m.panels.items[i].id,
        } };
    }

    pub fn next(p: *Pieces, item: ObjectId) ObjectId {
        p.n = if (p.item == item) p.n + 1 else 0;
        p.item = item;
        return pieceId(item, p.parent, p.n);
    }
};

const Elements = std.AutoHashMapUnmanaged(ObjectId, u64);

fn valueOf(c: model.sketch_.Constraint) f64 {
    return switch (c.kind) {
        inline else => |x| if (@typeInfo(@TypeOf(x)) == .@"struct" and @hasField(@TypeOf(x), "value")) (if (@TypeOf(x.value) == f64) x.value else 0) else 0,
    };
}

fn valueless(c: model.sketch_.Constraint) model.sketch_.Constraint {
    var out = c;
    switch (out.kind) {
        inline else => |*x| if (@typeInfo(@TypeOf(x.*)) == .@"struct" and @hasField(@TypeOf(x.*), "value")) {
            if (@TypeOf(x.value) == f64) x.value = 0;
        },
    }
    return out;
}

/// A solve ends a hair elsewhere each time: a tenth of a nanometre is no
/// change.
fn near(h: *std.hash.Wyhash, v: f64) void {
    const x: i64 = if (std.math.isFinite(v)) @intFromFloat(@round(std.math.clamp(v, -1e9, 1e9) * 1e7)) else std.math.maxInt(i64);
    h.update(std.mem.asBytes(&x));
}

fn sketchElements(gpa: Allocator, id: ObjectId, s: *const model.sketch_.Sketch) Allocator.Error!Elements {
    var out: Elements = .empty;
    errdefer out.deinit(gpa);
    for (s.geometry.items, 0..) |g, k| {
        if (g.removed or g.reference) continue;
        var h: std.hash.Wyhash = .init(0);
        hashOf(&h, g);
        var buf: [10]model.sketch_.VarId = undefined;
        for (s.varsOf(g, &buf)) |v| if (v < s.vars.items.len) near(&h, s.vars.items[v]);
        try out.put(gpa, curveId(id, k), h.final());
    }
    for (s.constraints.items) |c| {
        var h: std.hash.Wyhash = .init(0);
        hashOf(&h, valueless(c));
        near(&h, valueOf(c));
        const e = try out.getOrPutValue(gpa, constraintId(id, c), 0);
        e.value_ptr.* ^= h.final();
    }
    return out;
}

fn sheetElements(gpa: Allocator, sh: *const model.LegendSheet) Allocator.Error!Elements {
    var out: Elements = .empty;
    errdefer out.deinit(gpa);
    const styled = sh.style.props.items.len > 0 or sh.style.inherited.len > 0;
    var it = sh.eachCell();
    while (it.next()) |c| {
        var h: std.hash.Wyhash = .init(0);
        h.update(c.cell.text());
        if (c.cell.formula()) |f| hashFormula(&h, f);
        if (styled) for ([_][]const u8{ "fill", "ink", "weight", "align", "format" }) |key| {
            hashOf(&h, sh.style.get(c.row, c.col, key));
        };
        try out.put(gpa, cellId(sh.id, sh.trackAt(.rows, c.row), sh.trackAt(.cols, c.col)), h.final());
    }
    return out;
}

/// What a formula says and what it comes to.
fn hashFormula(h: *std.hash.Wyhash, f: *const sheet_model.Formula) void {
    h.update(f.source);
    if (f.fault) |x| h.update(x);
    if (f.value) |v| switch (v) {
        .text => |s| h.update(s),
        else => h.update(std.mem.asBytes(&(v.number() orelse @as(f64, 0)))),
    };
}

var engine_: gom.React = undefined;
var engine_ready: bool = false;
var engine_lock: std.Io.Mutex = .init;

/// The steps, defined at the first use: one set for the program.
fn engine() *gom.React {
    if (@atomicLoad(bool, &engine_ready, .acquire)) return &engine_;
    const r = space_list.registry();
    const io = std.Io.Threaded.global_single_threaded.io();
    engine_lock.lockUncancelable(io);
    defer engine_lock.unlock(io);
    if (!engine_ready) {
        engine_ = .{ .r = r, .al = std.heap.page_allocator };
        define(&engine_) catch @panic("the document's steps could not be defined");
        @atomicStore(bool, &engine_ready, true, .release);
    }
    return &engine_;
}

fn define(rt: *gom.React) !void {
    try rt.register(Part);
    _ = try rt.step(.{
        .name = "part.stamp",
        .on = Part,
        .reads = .{"own"},
        .via = .{ .{ "from", Part, "whole" }, .{ "layer", Part, "stamp" } },
        .writes = .{"stamp"},
        .run = Reactive.stampStep,
    });
    // Things refer to each other in rings (a sketch and its drawing). A
    // turn written twice is the same turn, so a ring ends at its second
    // round.
    _ = try rt.step(.{
        .name = "part.whole",
        .on = Part,
        .reads = .{ "stamp", "members" },
        .via = .{.{ "holds", Part, "whole" }},
        .writes = .{"whole"},
        .run = Reactive.wholeStep,
        .iterate = .{ .rounds = 8 },
    });
    _ = try rt.effect(.{
        .name = "part.signal",
        .on = Part,
        .reads = .{ "stamp", "placed" },
        .run = Reactive.signalEffect,
    });
}

/// What is kept of one document. Stays where it is made: its steps find it
/// from its context.
pub const Reactive = struct {
    gpa: Allocator,
    react: gom.Context,
    parts: std.AutoHashMapUnmanaged(ObjectId, Obj) = .empty,
    /// Counts what was taken in; what a stamp is.
    turn: u64 = 0,
    signals: std.ArrayList(ObjectId) = .empty,
    /// The elements of each sheet and sketch, and (`.none`) the pieces laid
    /// out: their digests.
    elements: std.AutoHashMapUnmanaged(ObjectId, Elements) = .empty,
    /// One sync's.
    scratch: std.heap.ArenaAllocator,
    looks: Looks = .{},

    pub fn init(gpa: Allocator) Reactive {
        return .{ .gpa = gpa, .react = .init(engine(), gpa), .scratch = .init(gpa) };
    }

    pub fn deinit(r: *Reactive) void {
        const reg = space_list.registry();
        var it = r.parts.valueIterator();
        while (it.next()) |o| r.freeRefs(partOf(o.*));
        r.react.deinit();
        it = r.parts.valueIterator();
        while (it.next()) |o| reg.destroy(r.gpa, o.*);
        r.parts.deinit(r.gpa);
        r.signals.deinit(r.gpa);
        var el = r.elements.valueIterator();
        while (el.next()) |e| e.deinit(r.gpa);
        r.elements.deinit(r.gpa);
        r.looks.deinit(r.gpa);
        r.scratch.deinit();
        r.* = undefined;
    }

    /// The document as it is now: what of it changed is signalled, and
    /// what follows from that.
    pub fn sync(r: *Reactive, m: *const Model) Allocator.Error!void {
        _ = r.scratch.reset(.retain_capacity);
        const recs = try lookAt(r.scratch.allocator(), r.gpa, &r.looks, m);
        r.turn += 1;
        const t = &r.react.txns;
        t.begin();
        // (Ended whatever happens: what was taken in goes on.)
        defer t.end();
        for (recs.values()) |*rec| {
            const g = try r.parts.getOrPut(r.gpa, rec.id);
            if (!g.found_existing) {
                errdefer _ = r.parts.remove(rec.id);
                g.value_ptr.* = t.createAs(Part) catch |e| return oom(e);
                partOf(g.value_ptr.*).* = .{ .id = rec.id, .type = rec.type, .own = rec.own, .members = rec.members };
            }
            rec.part = g.value_ptr.*;
        }
        for (recs.values()) |*rec| {
            const o = rec.part.?;
            const p = partOf(o);
            if (rec.elements) |x| if (p.own != rec.own or !r.elements.contains(rec.id)) try r.compare(rec.id, switch (x) {
                .sheet => |sh| try sheetElements(r.gpa, sh),
                .sketch => |s| try sketchElements(r.gpa, rec.id, s),
            });
            if (p.own != rec.own) r.react.set(o, Part, "own", rec.own) catch |e| return oom(e);
            if (p.members != rec.members) r.react.set(o, Part, "members", rec.members) catch |e| return oom(e);
            const from = try r.setRefs(&p.from, recs, rec, rec.from.items);
            const holds = try r.setRefs(&p.holds, recs, rec, rec.holds.items);
            const layer: gom.Ref(Part) = if (recs.get(rec.layer)) |l| .of(l.part) else .{};
            const moved = !layer.eql(p.layer);
            if (moved) p.layer = layer;
            if (from or holds or moved) try t.rewired(o);
        }
        if (r.parts.count() == recs.count()) return;
        var gone: std.ArrayList(ObjectId) = .empty;
        var it = r.parts.keyIterator();
        while (it.next()) |id| if (!recs.contains(id.*)) try gone.append(r.scratch.allocator(), id.*);
        for (gone.items) |id| {
            const o = r.parts.get(id).?;
            try t.destroy(o);
            r.freeRefs(partOf(o));
            _ = r.parts.remove(id);
            if (r.elements.fetchRemove(id)) |e| {
                var was = e.value;
                was.deinit(r.gpa);
            }
        }
    }

    /// The document as last laid out (`drawnOf`): what stands or looks
    /// otherwise than it did is signalled.
    pub fn laid(r: *Reactive, drawn: []const Drawn) Allocator.Error!void {
        r.turn += 1;
        const t = &r.react.txns;
        t.begin();
        defer t.end();
        var pieces: Elements = .empty;
        {
            errdefer pieces.deinit(r.gpa);
            for (drawn) |d| if (d.piece) try pieces.put(r.gpa, d.id, d.look);
        }
        try r.compare(.none, pieces);
        for (drawn) |d| {
            if (d.piece) continue;
            const o = r.parts.get(d.id) orelse continue;
            if (partOf(o).placed != d.look) r.react.set(o, Part, "placed", d.look) catch |e| return oom(e);
        }
    }

    /// Sketch `id` as shown while it is worked on, a tool's trial that is
    /// not in the document yet: its curves and constraints that are
    /// otherwise than last seen are signalled.
    pub fn sketchShown(r: *Reactive, id: ObjectId, s: *const model.sketch_.Sketch) Allocator.Error!void {
        if (r.parts.contains(id)) try r.compare(id, try sketchElements(r.gpa, id, s));
    }

    /// `now` (kept, or freed on an error) is what `owner`'s elements are:
    /// those new or otherwise are signalled.
    fn compare(r: *Reactive, owner: ObjectId, now: Elements) Allocator.Error!void {
        var new = now;
        errdefer new.deinit(r.gpa);
        const g = try r.elements.getOrPutValue(r.gpa, owner, .empty);
        var it = new.iterator();
        while (it.next()) |e| {
            if (g.value_ptr.get(e.key_ptr.*)) |was| if (was == e.value_ptr.*) continue;
            try r.signals.append(r.gpa, e.key_ptr.*);
        }
        g.value_ptr.deinit(r.gpa);
        g.value_ptr.* = new;
    }

    /// What was signalled since last asked, in no order, some perhaps
    /// twice. Good until the next `sync` or `laid`.
    pub fn take(r: *Reactive) []const ObjectId {
        const out = r.signals.items;
        r.signals.items.len = 0;
        return out;
    }

    /// The turn `id`, or something it is drawn from, last changed (0: no
    /// such thing).
    pub fn stampOf(r: *Reactive, id: ObjectId) u64 {
        const o = r.parts.get(id) orelse return 0;
        return r.react.get(o, Part, "stamp") catch 0;
    }

    /// The turn `id`, or anything in it, last changed.
    pub fn wholeOf(r: *Reactive, id: ObjectId) u64 {
        const o = r.parts.get(id) orelse return 0;
        return r.react.get(o, Part, "whole") catch 0;
    }

    /// What kind of thing `id` is: the name of its data's type.
    pub fn typeName(r: *const Reactive, id: ObjectId) []const u8 {
        const o = r.parts.get(id) orelse return "";
        const reg = space_list.registry();
        return if (partOf(o).type == 0) "Document" else reg.get(@enumFromInt(partOf(o).type)).?.name;
    }

    /// `list` made references to the parts `ids` name, those there are;
    /// whether it was not.
    fn setRefs(r: *Reactive, list: *[]gom.Ref(Part), recs: *const Recs, rec: *const Rec, ids: []const ObjectId) Allocator.Error!bool {
        const a = r.scratch.allocator();
        var want: std.ArrayList(gom.Ref(Part)) = try .initCapacity(a, ids.len);
        for (ids) |id| {
            if (id == rec.id) continue;
            const x = recs.get(id) orelse continue;
            want.appendAssumeCapacity(.of(x.part));
        }
        const same = want.items.len == list.len and for (want.items, list.*) |x, y| {
            if (!x.eql(y)) break false;
        } else true;
        if (same) return false;
        const new = try r.gpa.dupe(gom.Ref(Part), want.items);
        r.gpa.free(list.*);
        list.* = new;
        return true;
    }

    fn freeRefs(r: *Reactive, p: *Part) void {
        r.gpa.free(p.from);
        r.gpa.free(p.holds);
        p.from = &.{};
        p.holds = &.{};
    }

    fn of(c: *gom.react.Ctx) *Reactive {
        return @alignCast(@fieldParentPtr("react", c.cx));
    }

    fn stampStep(c: *gom.react.Ctx, _: *Part) anyerror!void {
        try c.set(Part, "stamp", of(c).turn);
    }

    fn wholeStep(c: *gom.react.Ctx, _: *Part) anyerror!void {
        try c.set(Part, "whole", of(c).turn);
    }

    fn signalEffect(c: *gom.react.Ctx, p: *Part) anyerror!?gom.react.Teardown {
        const r = of(c);
        try r.signals.append(r.gpa, p.id);
        return null;
    }

    fn oom(e: anyerror) Allocator.Error {
        return if (e == error.OutOfMemory) error.OutOfMemory else @panic("reactive: a part could not be written");
    }
};

fn partOf(o: Obj) *Part {
    return space_list.S.partAs(space_list.registry(), Part, o).?;
}

// What the document says ------------------------------------------------------

/// One thing with an ID, as the document has it.
const Rec = struct {
    id: ObjectId,
    type: u32 = 0,
    own: u64 = 0,
    members: u64 = 0,
    from: std.ArrayList(ObjectId) = .empty,
    holds: std.ArrayList(ObjectId) = .empty,
    layer: ObjectId = .none,
    part: ?Obj = null,
    /// What has elements of its own.
    elements: ?union(enum) { sheet: *const model.LegendSheet, sketch: *const model.sketch_.Sketch } = null,
};
const Recs = std.AutoArrayHashMapUnmanaged(ObjectId, Rec);

/// What is known of each type, by its place in the registry; kept from one
/// look to the next.
const Looks = struct {
    kinds: []Kind = &.{},

    const Kind = enum(u8) {
        unknown,
        /// Its bytes say all of it.
        bytes,
        /// To be looked into.
        inside,
        /// A struct with an ID, a part of its own.
        part,
    };

    fn deinit(l: *Looks, gpa: Allocator) void {
        gpa.free(l.kinds);
    }

    fn of(l: *Looks, gpa: Allocator, r: *const Registry, t: TypeId) Allocator.Error!Kind {
        const i = t.index();
        if (i >= l.kinds.len) {
            const more = try gpa.alloc(Kind, r.count());
            @memset(more, .unknown);
            @memcpy(more[0..l.kinds.len], l.kinds);
            gpa.free(l.kinds);
            l.kinds = more;
        }
        if (l.kinds[i] == .unknown) {
            const k = try l.worksOut(gpa, r, t);
            l.kinds[i] = k;
        }
        return l.kinds[i];
    }

    fn worksOut(l: *Looks, gpa: Allocator, r: *const Registry, t: TypeId) Allocator.Error!Kind {
        const inf = r.get(t).?;
        if (inf.codec != null or t == r.idOf(ObjectId)) return .inside;
        switch (inf.type) {
            .void, .bool, .int, .float, .@"enum" => return .bytes,
            .array => |a| return if (!a.has_sentinel and try l.of(gpa, r, a.child) == .bytes) .bytes else .inside,
            .@"struct" => |st| {
                for (st.fields) |f| if (std.mem.eql(u8, f.name, "id") and f.type == r.idOf(ObjectId)) {
                    inline for (inlined) |T| if (r.idOf(T) == t) return .inside;
                    return .part;
                };
                if (st.list or st.saved != null) return .inside;
                // With no gap between its fields: what is there is no one's.
                var n: u64 = 0;
                for (st.fields) |f| {
                    if (f.notes.unsaved or try l.of(gpa, r, f.type) != .bytes) return .inside;
                    n += r.get(f.type).?.size;
                }
                return if (n == inf.size) .bytes else .inside;
            },
            else => return .inside,
        }
    }
};

/// Structs with an ID that are a piece of what holds them.
/// (A sheet's cells and rows are its elements, `sheetElements`.)
const sheet_model = @import("graven_sheet").model;
const inlined = .{ model.ControlPoint, model.PrototypeSketch, sheet_model.Placed, sheet_model.SheetRow, sheet_model.CellLink };

/// The class of each object by type, and where its ID is in it.
const Class = struct {
    /// Its data's type.
    data: TypeId,
    data_at: u32,
    id_at: ?u32,
    kind: enum { other, space, panel, tile, flow, track, grid, item, group, formula },
    /// Made from a file and replaced whole: long lists of numbers in it
    /// are looked at here and there.
    from_file: bool,
};

const classes = blk: {
    @setEvalBranchQuota(100_000);
    var out: []const type = &.{};
    for (std.enums.values(space_list.Kind)) |k| out = out ++ .{space_list.Data(k)};
    for (space_list.item_lists) |e| out = out ++ .{e[1].Data};
    for (space_list.child_classes) |C| out = out ++ .{C.Data};
    break :blk out;
};

fn classOf(r: *const Registry, o: Obj) ?Class {
    // (The static table's IDs are few and first.)
    const S = struct {
        var table: [256]?Class = @splat(null);
        var ready: bool = false;
        var lock: std.Io.Mutex = .init;
    };
    if (!@atomicLoad(bool, &S.ready, .acquire)) {
        const io = std.Io.Threaded.global_single_threaded.io();
        S.lock.lockUncancelable(io);
        defer S.lock.unlock(io);
        if (!S.ready) {
            inline for (classes) |T| {
                const C = space_list.RefOf(T).Target;
                const L = comptime blk: {
                    @setEvalBranchQuota(100_000);
                    break :blk gom.layoutOf(C);
                };
                const field = comptime space_list.dataFieldOf(T);
                const at = comptime L.offsets[L.offsets.len - 1] + @offsetOf(C, field);
                S.table[r.idOf(C).?.index()] = .{
                    .data = r.idOf(T).?,
                    .data_at = at,
                    .id_at = if (comptime @hasField(T, "id")) at + @offsetOf(T, "id") else null,
                    .kind = switch (T) {
                        model.Space => .space,
                        model.Face => .panel,
                        model.Tile => .tile,
                        model.Flow => .flow,
                        model.TileRegion => .track,
                        model.Grid => .grid,
                        else => .other,
                    },
                    .from_file = T == model.ImageFile or T == model.Reference3d or T == model.MachineProgram,
                };
            }
            @atomicStore(bool, &S.ready, true, .release);
        }
    }
    const i = o.type.index();
    return if (i < S.table.len) S.table[i] else null;
}

/// Everything with an ID in `m`, all of `a`'s.
fn lookAt(a: Allocator, gpa: Allocator, looks: *Looks, m: *const Model) Allocator.Error!*Recs {
    @setEvalBranchQuota(100_000);
    const recs = try a.create(Recs);
    recs.* = .empty;
    var w: Look = .{ .a = a, .gpa = gpa, .r = space_list.registry(), .looks = looks, .m = m, .recs = recs, .hash = .init(0), .rec = .{ .id = .none }, .kind = .space };
    inline for (@typeInfo(Model).@"struct".field_names) |f| {
        const F = @FieldType(Model, f);
        if (comptime @typeInfo(F) == .@"struct" and @hasField(F, "items") and @hasField(F, "capacity")) {
            const T = std.meta.Child(@FieldType(F, "items"));
            if (comptime @typeInfo(T) == .pointer) for (@field(m, f).items) |p| {
                const o = space_list.objectOfData(std.meta.Child(T), p);
                try w.object(o, classOf(w.r, o).?);
            };
        } else if (comptime model.isRootField(f) and !std.mem.eql(u8, f, "logic")) {
            // The document's own.
            if (w.r.idOf(F)) |t| {
                w.hash.update(f);
                try w.value(t, @ptrCast(&@field(m, f)));
            }
        }
    }
    w.rec.id = document;
    try w.done();
    // What a track holds is its flow's.
    for (m.flows.items) |f| {
        if (f.id == .none) continue;
        var it = f.trackIds();
        while (it.next()) |id| if (recs.getPtr(id)) |t| try t.holds.append(a, f.id);
    }
    // What a space holds is its panels (they name it, not it them).
    for (m.panels.items) |p| {
        const sp = space_list.deref(model.Space, p.space) orelse continue;
        if (p.id != .none) if (recs.getPtr(sp.id)) |t| try t.holds.append(a, p.id);
    }
    // What a thing holds is not also what it is drawn from: a grid is
    // the same grid with another tile in it.
    //
    // Nor is a slot, or a tile, drawn from the sheet that fills it: what a
    // cell says is written into its own tile (`syncSheets`), so a tile
    // changes with its cell, not with every cell.
    const sheet: u32 = @intCast(w.r.idOf(model.LegendSheet).?.index());
    const slot: u32 = @intCast(w.r.idOf(model.TileTrack).?.index());
    const tile: u32 = @intCast(w.r.idOf(model.Tile).?.index());
    for (recs.values()) |*rec| {
        const filled = rec.type == slot or rec.type == tile;
        if (rec.holds.items.len == 0 and !filled) continue;
        var n: usize = 0;
        for (rec.from.items) |id| {
            if (std.mem.indexOfScalar(ObjectId, rec.holds.items, id) != null) continue;
            if (filled) if (recs.get(id)) |x| if (x.type == sheet) continue;
            rec.from.items[n] = id;
            n += 1;
        }
        rec.from.shrinkRetainingCapacity(n);
    }
    return recs;
}

/// The document's own fields, as a part: title, units, what is current.
pub const document: ObjectId = @fromBackingInt(@intCast(1));

const Look = struct {
    a: Allocator,
    gpa: Allocator,
    r: *const Registry,
    looks: *Looks,
    m: *const Model,
    recs: *Recs,
    /// The part being looked at.
    rec: Rec,
    kind: @FieldType(Class, "kind") = .other,
    from_file: bool = false,
    hash: std.hash.Wyhash,
    /// Of what it holds.
    member_hash: std.hash.Wyhash = .init(0),

    fn done(w: *Look) Allocator.Error!void {
        w.rec.own = w.hash.final();
        w.rec.members = w.member_hash.final();
        try w.recs.put(w.a, w.rec.id, w.rec);
    }

    /// The thing with ID `id`, its data of type `t` at `ptr`, a part of its
    /// own, held by the one being looked at.
    fn part(w: *Look, id: ObjectId, t: TypeId, ptr: *const anyopaque, kind: @FieldType(Class, "kind"), from_file: bool) Allocator.Error!void {
        var in: Look = .{ .a = w.a, .gpa = w.gpa, .r = w.r, .looks = w.looks, .m = w.m, .recs = w.recs, .rec = .{ .id = id, .type = @intCast(t.index()) }, .kind = kind, .from_file = from_file, .hash = .init(0) };
        const lg = &w.m.logic;
        if (lg.places.get(id)) |p| in.hash.update(std.mem.asBytes(&[2]f64{ p.x, p.y }));
        if (lg.names.get(id)) |n| in.hash.update(n);
        if (lg.looks.get(id)) |l| if (w.r.idOf(model.LayerLook)) |lt| try in.value(lt, &l);
        if (lg.s.layerOf(id)) |l| in.rec.layer = l;
        // What is above what, on a layer.
        if (lg.s.membersOf(id)) |ms| for (0..ms.len()) |k| in.member_hash.update(std.mem.asBytes(&ms.at(@intCast(k))));
        if (t == w.r.idOf(model.LegendSheet)) in.rec.elements = .{ .sheet = @ptrCast(@alignCast(ptr)) };
        if (t == w.r.idOf(model.SketchItem)) in.rec.elements = .{ .sketch = &@as(*const model.SketchItem, @ptrCast(@alignCast(ptr))).sketch };
        try in.fields(t, @ptrCast(ptr));
        try in.done();
    }

    fn held(w: *Look, id: ObjectId) Allocator.Error!void {
        w.member_hash.update(std.mem.asBytes(&id));
        try w.rec.holds.append(w.a, id);
    }

    fn object(w: *Look, o: Obj, c: Class) Allocator.Error!void {
        const ptr = o.bytes() + c.data_at;
        const id: ObjectId = if (c.id_at) |at| @as(*const ObjectId, @ptrCast(@alignCast(o.bytes() + at))).* else .none;
        if (id == .none) return w.fields(c.data, ptr);
        try w.part(id, c.data, ptr, c.kind, c.from_file);
    }

    fn value(w: *Look, t: TypeId, ptr: *const anyopaque) Allocator.Error!void {
        const inf = w.r.get(t).?;
        const bytes: [*]const u8 = @ptrCast(ptr);
        switch (try w.looks.of(w.gpa, w.r, t)) {
            .bytes => return w.hash.update(bytes[0..inf.size]),
            .part => {
                const at = for (inf.type.@"struct".fields) |f| {
                    if (std.mem.eql(u8, f.name, "id")) break f.offset;
                } else unreachable;
                const id = @as(*const ObjectId, @ptrCast(@alignCast(bytes + at))).*;
                if (id == .none) return w.fields(t, bytes);
                try w.held(id);
                return w.part(id, t, ptr, if (w.r.idOf(model.Item) == t) .item else if (w.r.idOf(model.Group) == t) .group else .other, false);
            },
            else => {},
        }
        if (t == w.r.idOf(ObjectId)) {
            const id = @as(*const ObjectId, @ptrCast(@alignCast(ptr))).*;
            w.hash.update(std.mem.asBytes(&id));
            if (id != .none) try w.names(id, null);
            return;
        }
        if (space_list.childrenOf(w.r, t)) |list| {
            for (0..list.count(ptr)) |k| {
                const o = list.at(ptr, k);
                const c = classOf(w.r, o).?;
                if (c.id_at) |at| {
                    const id = @as(*const ObjectId, @ptrCast(@alignCast(o.bytes() + at))).*;
                    if (id != .none) try w.held(id);
                }
                try w.object(o, c);
            }
            return;
        }
        if (inf.codec) |cd| {
            const fi = w.r.get(cd.file).?;
            const form = w.a.rawAlloc(@max(1, fi.size), fi.alignment, @returnAddress()) orelse return error.OutOfMemory;
            try cd.to(w.a, ptr, form);
            return w.value(cd.file, form);
        }
        switch (inf.type) {
            .@"struct" => try w.fields(t, bytes),
            .array => |arr| {
                const n = w.r.get(arr.child).?.size;
                for (0..arr.len) |k| try w.value(arr.child, bytes + k * n);
            },
            .optional => |o| {
                const p = o.get(@constCast(ptr));
                w.hash.update(&.{@intFromBool(p != null)});
                if (p) |x| if (gom.serial.writable(w.r, o.child)) try w.value(o.child, x);
            },
            .@"union" => |u| if (u.reachable()) {
                const k = u.active(ptr);
                w.hash.update(std.mem.asBytes(&k));
                const f = u.fields[k];
                if (gom.serial.writable(w.r, f.type)) try w.value(f.type, u.payload(@constCast(ptr)));
            },
            .pointer => |p| {
                if (!gom.serial.writable(w.r, t)) return;
                if (p.size == .one) return w.value(p.child, @as(*const *const anyopaque, @ptrCast(@alignCast(ptr))).*);
                const sl = @as(*const []const u8, @ptrCast(@alignCast(ptr))).*;
                try w.items(p.child, sl.ptr, sl.len);
            },
            .ref => {
                const s: *const gom.RefSlot = @ptrCast(@alignCast(ptr));
                const o = s.get() orelse return w.hash.update(&.{0});
                try w.refers(o);
            },
            else => {},
        }
    }

    /// `len` values of type `t`, one after another.
    fn items(w: *Look, t: TypeId, ptr: [*]const u8, len: usize) Allocator.Error!void {
        w.hash.update(std.mem.asBytes(&len));
        if (len == 0) return;
        const n = w.r.get(t).?.size;
        if (try w.looks.of(w.gpa, w.r, t) == .bytes) {
            const all = ptr[0 .. len * n];
            const some = 1 << 16;
            if (!w.from_file or all.len <= some) return w.hash.update(all);
            const step = all.len / 64;
            for (0..64) |k| w.hash.update(all[k * step ..][0..@min(step, some / 64)]);
            return;
        }
        for (0..len) |k| try w.value(t, ptr + k * n);
    }

    /// The fields of a struct of type `t` at `bytes`, those a file would
    /// hold.
    fn fields(w: *Look, t: TypeId, bytes: [*]const u8) Allocator.Error!void {
        const inf = w.r.get(t).?;
        const st = inf.type.@"struct";
        if (st.list) {
            for (st.fields) |f| if (std.mem.eql(u8, f.name, "items")) try w.value(f.type, bytes + f.offset);
            return;
        }
        var from = bytes;
        if (st.saved) |sv| {
            const tmp = w.a.rawAlloc(@max(1, inf.size), inf.alignment, @returnAddress()) orelse return error.OutOfMemory;
            sv(bytes, tmp);
            from = tmp;
        }
        for (st.fields) |f| if (!f.notes.unsaved and gom.serial.writable(w.r, f.type)) try w.value(f.type, from + f.offset);
    }

    /// A reference to object `o`.
    fn refers(w: *Look, o: Obj) Allocator.Error!void {
        const c = classOf(w.r, o) orelse return w.formula(o);
        const id: ObjectId = if (c.id_at) |at| @as(*const ObjectId, @ptrCast(@alignCast(o.bytes() + at))).* else .none;
        w.hash.update(std.mem.asBytes(&id));
        if (id != .none) try w.names(id, c.kind);
    }

    /// A formula is its cell's: what was typed, and what it comes to.
    fn formula(w: *Look, o: Obj) Allocator.Error!void {
        const f = w.r.partAs(sheet_model.Formula, o) orelse return;
        hashFormula(&w.hash, f);
    }

    /// The part being looked at names `id` (an object of class kind `to`,
    /// null: by ID alone).
    fn names(w: *Look, id: ObjectId, to: ?@FieldType(Class, "kind")) Allocator.Error!void {
        const what: enum { nothing, from, holds } = switch (w.kind) {
            // Where it is, not what it is drawn from.
            .panel => if (to == .space) .nothing else .from,
            // Its tracks take their text from it, by their order; its items
            // are held already.
            .flow => if (to == null) .nothing else .from,
            // What is shown in it.
            .space, .group => .holds,
            .item, .grid => if (to == .tile) .holds else .from,
            else => .from,
        };
        const list = switch (what) {
            .nothing => return,
            .from => &w.rec.from,
            .holds => &w.rec.holds,
        };
        // (Mostly the one before again: a run of runs in one style.)
        if (list.items.len > 0 and list.items[list.items.len - 1] == id) return;
        if (list.items.len < 64 and std.mem.indexOfScalar(ObjectId, list.items, id) != null) return;
        try list.append(w.a, id);
    }
};

// How it is laid out ----------------------------------------------------------

/// How each thing in `placed` (by `Model.parentSlot`) lies and looks,
/// `gpa`'s: tracks, runs of text, tiles, panels' art. For the thread that
/// laid it out.
pub fn drawnOf(gpa: Allocator, m: *const Model, placed: []const place.Placed) Allocator.Error![]Drawn {
    var by: std.AutoArrayHashMapUnmanaged(ObjectId, std.hash.Wyhash) = .empty;
    defer by.deinit(gpa);
    var pieces: std.AutoArrayHashMapUnmanaged(ObjectId, void) = .empty;
    defer pieces.deinit(gpa);
    const S = struct {
        fn at(g: Allocator, b: *@TypeOf(by), id: ObjectId) Allocator.Error!*std.hash.Wyhash {
            const e = try b.getOrPut(g, id);
            if (!e.found_existing) e.value_ptr.* = .init(0);
            return e.value_ptr;
        }
    };
    for (placed, 0..) |*p, k| {
        const parent = m.parentAt(k);
        for ([_][]const place.PlacedTile{ p.tiles, p.backs }) |list| for (list) |t| hashOf(try S.at(gpa, &by, t.id), t);
        for ([_][]const place.PlacedLabel{ p.labels, p.back_labels }) |list| {
            var nth: Pieces = .of(m, parent);
            for (list) |l| {
                const id: ObjectId = if (l.run) |run| blk: {
                    const its = m.flowItems(run.parent, run.region);
                    break :blk if (run.item < its.len) its[run.item].id else .none;
                } else l.tile orelse .none;
                if (id == .none) continue;
                // (Where its run is in the flow is not how it looks.)
                const look = .{ l.box, l.origin, l.lin, l.color, l.annotation, inkOf(l.render) };
                hashOf(try S.at(gpa, &by, id), look);
                if (l.run == null) continue;
                const piece = nth.next(id);
                hashOf(try S.at(gpa, &by, piece), look);
                try pieces.put(gpa, piece, {});
            }
        }
        for (p.tracks) |t| {
            const rs = m.regionsIn(t.parent);
            if (t.member >= rs.len) continue;
            hashOf(try S.at(gpa, &by, rs[t.member].id), .{ t.box, t.origin, t.map, t.band });
        }
        const arts = m.artIn(parent);
        for (p.art) |x| if (x.index < arts.len) hashOf(try S.at(gpa, &by, arts[x.index].id), x);
    }
    const out = try gpa.alloc(Drawn, by.count());
    // (0 is not laid out.)
    for (out, by.keys(), by.values()) |*o, id, *h| o.* = .{ .id = id, .look = h.final() | 1, .piece = pieces.contains(id) };
    return out;
}

/// What a render draws, as a digest: not where in its source each glyph
/// comes from, as a run typed into is rendered anew, whole.
fn inkOf(r: *const @import("render.zig").Render) u64 {
    var h: std.hash.Wyhash = .init(0);
    for (r.items) |it| switch (it) {
        .glyph => |g| {
            hashOf(&h, .{ g.face, g.gid, g.faint, g.grow });
            inline for (@typeInfo(@TypeOf(g.transform)).@"struct".field_names) |f| near(&h, @field(g.transform, f));
        },
        .path => |x| hashOf(&h, .{ x.outline, x.role }),
    };
    return h.final();
}

/// `v` into `h`, whatever it points to with it.
fn hashOf(h: *std.hash.Wyhash, v: anytype) void {
    const T = @TypeOf(v);
    switch (@typeInfo(T)) {
        .void => {},
        .bool, .int, .float, .@"enum" => h.update(std.mem.asBytes(&v)),
        .optional => {
            h.update(&.{@intFromBool(v != null)});
            if (v) |x| hashOf(h, x);
        },
        .array => for (v) |x| hashOf(h, x),
        .pointer => |p| if (p.size == .slice) {
            h.update(std.mem.asBytes(&v.len));
            if (p.child == u8 or p.child == f64) return h.update(std.mem.sliceAsBytes(v));
            for (v) |x| hashOf(h, x);
        } else hashOf(h, v.*),
        .@"struct" => |s| inline for (s.field_names) |f| hashOf(h, @field(v, f)),
        .@"union" => switch (v) {
            inline else => |x, tag| {
                h.update(std.mem.asBytes(&tag));
                hashOf(h, x);
            },
        },
        else => @compileError("no digest of " ++ @typeName(T)),
    }
}
