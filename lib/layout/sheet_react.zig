//! The document's sheets on the reactive model (gom4z's `react` layer;
//! Mnemopyx, 2026-12-19: "getting Graven sheets onto the reactive
//! design"). Each sheet is an object whose `edits` is `$state`; the step
//! `sheet.formulas` takes its formulas in when it changes
//! (`Calc.syncSheet`), and when a sheet it names (`sources`: references
//! to the sheets its formulas read) changes its `values`. A model's sync
//! is one transaction: the sheets' edits set, then the safepoint pulls
//! what is subscribed (the document, which reads every sheet, and the
//! sheet views open).
//!
//! Each formula is an object too: its step `formula.value` runs it as Wasm
//! (`Calc.compiled`) when a formula it reads has another result, or a cell
//! it reads outside formulas changed (`inputs`).
//!
//! The engine is code, not data (Mnemopyx, 2026-12-26: "Engine is code
//! that operates on context"): the steps are defined once for the program
//! (`engine`), and what is worked out for one document is its `Context`,
//! made for each document, or copy of one, whose sheets are worked out.
//! The model holds it as an address only (`Model.sheet_context`), so its
//! types are not in the object model's type table.

const std = @import("std");
const Allocator = std.mem.Allocator;
const gom = @import("gom4z");
const space_list = @import("space_list.zig");
const model = @import("model.zig");
const calc_ = @import("graven_sheet").calc;
const values = @import("graven_sheet").values;

pub const Obj = gom.Obj;
pub const Sub = gom.react.Sub;
const SheetObj = space_list.Sheet;
const sheet_model = @import("graven_sheet").model;
const Formula = sheet_model.Formula;
const FormulaRef = sheet_model.FormulaRef;

/// A tile's slot reading a sheet cell, as a reactive reference to it
/// (Mnemopyx, 2026-12-20: "Grid/tile text slots that pull from legends in
/// sheets should use reactive references to sheet cells"): the sheet it
/// reads (`sheet`), the formula in
/// that cell if there is one (`formula`, whose `result` moves when its
/// value does), and the cell itself (`at`, `$state`: its place and its
/// content, moved when the tile's number changes, the slot reads another
/// cell, or the cell's text is replaced; cells are not objects of their
/// own). Its step `slot.text` reads
/// the cell as it shows and moves `shown` when that text changed; the
/// model then writes those slots alone. Derived: never saved, made again
/// with the context.
pub const SlotLink = struct {
    pub const _class = .{};
    pub const _fields = .{ .sheet = .unsaved, .formula = .unsaved, .tile = .unsaved, .track = .unsaved, .row = .unsaved, .col = .unsaved, .at = .unsaved, .text = .unsaved, .shown = .unsaved, .fresh = .unsaved };
    pub const _react = .{ .state = .{ "at", "shown" } };
    sheet: gom.Ref(SheetObj) = .{},
    formula: ?FormulaRef = null,
    /// The slot: its tile and its track (their IDs' bits).
    tile: u128 = 0,
    track: u128 = 0,
    row: u32 = 0,
    col: u32 = 0,
    at: u64 = 0,
    /// The cell's text as it shows (a formula's value), as last read.
    text: []const u8 = "",
    shown: u64 = 0,
    /// Not read yet: written once whatever its text (the slot may hold
    /// another's).
    fresh: bool = true,
};

/// A slot to read a cell: tile `tile`'s track `track` from sheet index
/// `sheet`'s grid cell `row`, `col`.
pub const SlotWant = struct { tile: u128, track: u128, sheet: usize, row: u32, col: u32 };

var engine_: gom.React = undefined;
var engine_ready: bool = false;
var engine_lock: std.Io.Mutex = .init;

/// The steps of the sheets, defined at the first use: one set for every
/// document and thread, unchanged from then on.
fn engine() *gom.React {
    if (@atomicLoad(bool, &engine_ready, .acquire)) return &engine_;
    const r = space_list.registry();
    const io = std.Io.Threaded.global_single_threaded.io();
    engine_lock.lockUncancelable(io);
    defer engine_lock.unlock(io);
    if (!engine_ready) {
        engine_ = .{ .r = r, .al = std.heap.page_allocator };
        define(&engine_) catch @panic("the sheets' steps could not be defined");
        @atomicStore(bool, &engine_ready, true, .release);
    }
    return &engine_;
}

fn define(rt: *gom.React) !void {
    try rt.register(SheetObj);
    _ = try rt.step(.{
        .name = "sheet.formulas",
        .on = SheetObj,
        .reads = .{"edits"},
        .via = .{.{ "sources", SheetObj, "values" }},
        .writes = .{"values"},
        .run = Context.sheetStep,
    });
    // One node per formula (Mnemopyx, 2026-12-20: each run in a
    // lightweight context, tied into the reactive system).
    try rt.register(Formula);
    _ = try rt.step(.{
        .name = "formula.value",
        .on = Formula,
        .reads = .{"inputs"},
        .via = .{.{ "reads", Formula, "result" }},
        .writes = .{"result"},
        .run = Context.formulaStep,
    });
    try rt.register(SlotLink);
    _ = try rt.step(.{
        .name = "slot.text",
        .on = SlotLink,
        .reads = .{"at"},
        .via = .{.{ "formula", Formula, "result" }},
        .writes = .{"shown"},
        .run = Context.slotStep,
    });
}

/// What the sheet engine keeps of one document: its reactive state and
/// transactions, its calc, and what is subscribed. Kept in the model's
/// arena, and made again when the sheets' shape changes.
pub const Context = struct {
    react: gom.Context,
    calc: *calc_.Calc,
    /// The sheets as the last sync gave them (the steps read them).
    sheets: []const *model.LegendSheet = &.{},
    /// Every sheet's object, by sheet index, as last tracked.
    objects: std.ArrayList(Obj) = .empty,
    /// The document's subscriptions (one per sheet): what drives the
    /// document's content reads every sheet.
    subs: std.ArrayList(gom.react.Sub) = .empty,
    /// Every formula object taken in, with the document's subscription
    /// to its result.
    formulas: std.AutoArrayHashMapUnmanaged(Obj, Sub) = .empty,
    /// Formulas on a loop of reads (found at each sync): no value.
    on_loop: std.AutoHashMapUnmanaged(Obj, void) = .empty,
    /// Every slot reading a cell, by its tile and track, with the
    /// document's subscription to it.
    links: std.AutoArrayHashMapUnmanaged([2]u128, struct { obj: Obj, sub: Sub }) = .empty,
    /// Links whose text changed since the model last wrote their slots
    /// (`slotsWritten`).
    links_changed: std.ArrayList(Obj) = .empty,
    /// How many steps of each kind the last sync ran.
    ran: Ran = .{},

    pub const Ran = struct { sheets: usize = 0, formulas: usize = 0, links: usize = 0 };

    /// A context over `calc` (made in `al`, the model's arena).
    pub fn make(al: Allocator, calc: *calc_.Calc) Allocator.Error!*Context {
        const r = try al.create(Context);
        r.* = .{ .react = .init(engine(), al), .calc = calc };
        return r;
    }

    /// The slots reading cells as the model's tiles want them now (after
    /// `sync`, in the same sync), one transaction: a link made for each
    /// slot new to it, its references and its place set where they moved,
    /// links no longer wanted let go. Its end runs the links' steps that
    /// must; `links_changed` then holds the links whose text changed
    /// since it was last emptied (`slotsWritten`): a formula's step,
    /// earlier in the same sync, may already have run a link.
    pub fn syncSlots(r: *Context, wants: []const SlotWant) Allocator.Error!void {
        const reg = space_list.registry();
        var seen: std.AutoHashMapUnmanaged([2]u128, void) = .empty;
        defer seen.deinit(r.react.txns.al);
        r.react.txns.begin();
        for (wants) |w| {
            if (w.sheet >= r.objects.items.len or w.sheet >= r.sheets.len) continue;
            const key: [2]u128 = .{ w.tile, w.track };
            const seen_gop = try seen.getOrPut(r.react.txns.al, key);
            if (seen_gop.found_existing) continue;
            const gop = try r.links.getOrPut(r.react.txns.al, key);
            if (!gop.found_existing) {
                const obj = r.react.txns.createAs(SlotLink) catch |e| return oom(e);
                const l = space_list.S.partAs(reg, SlotLink, obj).?;
                l.* = .{ .tile = w.tile, .track = w.track };
                try r.react.track(obj);
                gop.value_ptr.* = .{ .obj = obj, .sub = r.react.subscribe(obj, SlotLink, "shown") catch |e| return oom(e) };
            }
            const obj = gop.value_ptr.obj;
            const l = space_list.S.partAs(reg, SlotLink, obj).?;
            const so = r.objects.items[w.sheet];
            const f: ?FormulaRef = if (r.sheets[w.sheet].cellAt(w.row, w.col)) |cell| switch (cell.content) {
                .formula => |x| x,
                else => null,
            } else null;
            const f_obj: ?Obj = if (f) |x| x.obj() else null;
            const l_f: ?Obj = if (l.formula) |x| x.obj() else null;
            if (!l.sheet.eql(.of(so)) or !sameObj(l_f, f_obj)) {
                l.sheet = .of(so);
                l.formula = f;
                try r.react.txns.rewired(obj);
            }
            var h = std.hash.Wyhash.init(0x51);
            h.update(std.mem.asBytes(&so.addr()));
            h.update(std.mem.asBytes(&w.row));
            h.update(std.mem.asBytes(&w.col));
            // The cell's content as it is (a new text is a new slice): a
            // plain cell's edit reaches its slot by this alone.
            const t = r.sheets[w.sheet].gridCell(w.row, w.col);
            h.update(std.mem.asBytes(&@intFromPtr(t.ptr)));
            h.update(std.mem.asBytes(&t.len));
            const at = h.final() | 1;
            if (at != l.at) {
                l.row = w.row;
                l.col = w.col;
                r.react.set(obj, SlotLink, "at", at) catch |e| return oom(e);
            }
        }
        // Slots no longer reading a cell: let go (their text stays).
        var k: usize = 0;
        while (k < r.links.count()) {
            if (seen.contains(r.links.keys()[k])) {
                k += 1;
                continue;
            }
            const v = r.links.values()[k];
            r.react.unsubscribe(v.sub);
            r.links.swapRemoveAt(k);
            if (v.obj.indexIn(r.links_changed.items)) |i| _ = r.links_changed.swapRemove(i);
            try r.react.txns.destroy(v.obj);
        }
        r.react.txns.end();
    }

    /// The step `slot.text`: the cell read as it shows; `shown` moved,
    /// and the link noted, when that text changed.
    fn slotStep(c: *gom.react.Ctx, l: *SlotLink) anyerror!void {
        const r: *Context = @alignCast(@fieldParentPtr("react", c.cx));
        _ = try c.get(c.self(), SlotLink, "at");
        const so = l.sheet.obj() orelse return;
        if (l.formula) |f| if (f.obj()) |o| {
            _ = c.get(o, Formula, "result") catch |err| if (err != error.Cycle) return err;
        };
        r.ran.links += 1;
        const si = r.indexOf(so);
        const sh = r.sheets[si];
        var buf: [256]u8 = undefined;
        const t = if (l.formula != null and sh.valueCol(l.col))
            calc_.shown(r.sheets, r.calc, si, l.row, l.col, &buf)
        else
            sh.gridCell(l.row, l.col);
        if (!l.fresh and std.mem.eql(u8, t, l.text)) return;
        l.fresh = false;
        l.text = try r.react.txns.al.dupe(u8, t);
        try r.links_changed.append(r.react.txns.al, c.self());
        try c.set(SlotLink, "shown", l.shown +% 1);
    }

    /// The changed links taken (their slots written).
    pub fn slotsWritten(r: *Context) void {
        r.links_changed.clearRetainingCapacity();
    }

    /// A link's slot and text (for the model to write).
    pub fn linkOf(_: *const Context, obj: Obj) *const SlotLink {
        return space_list.S.partAs(space_list.registry(), SlotLink, obj).?;
    }

    fn oom(e: anyerror) Allocator.Error {
        return if (e == error.OutOfMemory) error.OutOfMemory else @panic("sheet_react: a sheet object could not be taken in");
    }

    /// Takes the sheets as they are now: one transaction, each sheet's
    /// `edits` set where its cells changed, its `sources` where the sheets
    /// its formulas name did; its end runs the steps that must.
    pub fn sync(r: *Context, sheets: []const *model.LegendSheet, al: Allocator) Allocator.Error!void {
        r.sheets = sheets;
        r.ran = .{};
        r.calc.begin(sheets);
        r.react.txns.begin();
        // Sheets taken in (the first sync: all of them; the calc is made
        // again, and this context with it, when sheets come or go).
        while (r.objects.items.len < sheets.len) {
            const obj = space_list.objectOf(.sheet, sheets[r.objects.items.len]);
            try r.objects.append(r.react.txns.al, obj);
            try r.react.track(obj);
            try r.subs.append(r.react.txns.al, r.react.subscribe(obj, SheetObj, "values") catch |e| return oom(e));
        }
        for (sheets, 0..) |_, s| {
            const obj = r.objects.items[s];
            const part = space_list.S.partAs(space_list.registry(), SheetObj, obj).?;
            const fp = r.calc.fingerprint(sheets, s);
            if (fp != part.edits) r.react.set(obj, SheetObj, "edits", fp) catch |e| return oom(e);
        }
        r.react.txns.end();
        try r.calc.finish(sheets, al);
        // The sheets each one's formulas name now (formulas typed were
        // taken by the steps): references changed in a transaction of
        // their own, which wires the steps again (and runs them once).
        var src: std.ArrayList(usize) = .empty;
        defer src.deinit(r.react.txns.al);
        var rewired = false;
        for (sheets, 0..) |_, s| {
            const obj = r.objects.items[s];
            const part = space_list.S.partAs(space_list.registry(), SheetObj, obj).?;
            try r.calc.sourcesOf(sheets, s, r.react.txns.al, &src);
            if (sameSources(part.sources, src.items, r.objects.items)) continue;
            if (!rewired) r.react.txns.begin();
            rewired = true;
            const refs = try r.react.txns.al.alloc(gom.Ref(SheetObj), src.items.len);
            for (src.items, refs) |i, *x| x.* = .of(r.objects.items[i]);
            part.sources = refs;
            try r.react.txns.rewired(obj);
        }
        if (rewired) r.react.txns.end();
        // What the step took is the sheet as it stands after reprinting
        // (formulas' texts printed again are new texts the calc has):
        // recorded without a write, as nothing is left to take.
        for (sheets, r.objects.items[0..sheets.len]) |_, obj|
            r.react.setQuiet(obj, SheetObj, "edits", r.calc.fingerprint(sheets, indexOf(r, obj)));
        try r.syncFormulas(sheets);
    }

    /// The formulas as the sheets hold them now, one transaction: each
    /// taken in once, its `inputs` set from its tree and the sheets it
    /// names, its `reads` from the formulas it reads; formulas no longer
    /// in any cell let go. Its end runs the formulas' steps that must, in
    /// the order their reads give.
    fn syncFormulas(r: *Context, sheets: []const *model.LegendSheet) Allocator.Error!void {
        const reg = sheet_model.registry();
        r.react.txns.begin();
        var seen: std.AutoHashMapUnmanaged(Obj, void) = .empty;
        defer seen.deinit(r.react.txns.al);
        var up: std.ArrayList(FormulaRef) = .empty;
        defer up.deinit(r.react.txns.al);
        var all: std.ArrayList(*const Formula) = .empty;
        defer all.deinit(r.react.txns.al);
        for (sheets) |sh| {
            var it = sh.eachCell();
            while (it.next()) |e| {
                const ref = switch (e.cell.content) {
                    .formula => |x| x,
                    else => continue,
                };
                const obj = ref.obj() orelse continue;
                const f = ref.get(reg) orelse continue;
                try seen.put(r.react.txns.al, obj, {});
                try all.append(r.react.txns.al, f);
                if (!r.formulas.contains(obj)) {
                    try r.react.track(obj);
                    const sub = r.react.subscribe(obj, Formula, "result") catch |err| return oom(err);
                    try r.formulas.put(r.react.txns.al, obj, sub);
                }
                // What it reads outside formulas: its tree and the cells
                // of the sheets it names (their fingerprints).
                var h = std.hash.Wyhash.init(0xf0);
                h.update(std.mem.asBytes(&@as(usize, if (f.parsed) |x| @intFromPtr(x) else 0)));
                for (f.targets) |tg| {
                    for (sheets, 0..) |o, oi| if (o.id == tg.sheet_id) {
                        const op = space_list.S.partAs(space_list.registry(), SheetObj, r.objects.items[oi]).?;
                        h.update(std.mem.asBytes(&op.edits));
                    };
                }
                const inputs = h.final();
                if (inputs != f.inputs) r.react.set(obj, Formula, "inputs", inputs) catch |err| return oom(err);
                try r.calc.upstream(sheets, f, r.react.txns.al, &up);
                if (!sameRefs(f.reads, up.items)) {
                    f.reads = try r.react.txns.al.dupe(FormulaRef, up.items);
                    try r.react.txns.rewired(obj);
                }
            }
        }
        try r.calc.compiled.take(r.calc, all.items);
        try r.findLoops();
        // Formulas gone from the sheets (edited, cleared): let go.
        var k: usize = 0;
        while (k < r.formulas.count()) {
            const obj = r.formulas.keys()[k];
            if (seen.contains(obj)) {
                k += 1;
                continue;
            }
            r.react.unsubscribe(r.formulas.values()[k]);
            r.formulas.swapRemoveAt(k);
            if (reg.partAs(Formula, obj)) |f| r.calc.compiled.forget(f);
            try r.react.txns.destroy(obj);
        }
        r.react.txns.end();
        // Arrays standing alone spread over the cells beside them; the
        // formulas reading cells whose spilled value changed run again (a
        // few rounds: a spill read by another).
        var round: usize = 0;
        while (round < 4 and try r.calc.spillNodes(sheets)) : (round += 1) {
            r.react.txns.begin();
            for (r.formulas.keys()) |obj| {
                const f = reg.partAs(Formula, obj).?;
                var reads_spill = false;
                for (f.targets) |tg| for (r.calc.spill_diff.items) |pl| {
                    if (sheets[pl.s].id == tg.sheet_id) reads_spill = true;
                };
                if (!reads_spill) continue;
                try r.calc.upstream(sheets, f, r.react.txns.al, &up);
                if (!sameRefs(f.reads, up.items)) {
                    f.reads = try r.react.txns.al.dupe(FormulaRef, up.items);
                    try r.react.txns.rewired(obj);
                }
                r.react.set(obj, Formula, "inputs", f.inputs +% 1) catch |err| return oom(err);
            }
            r.react.txns.end();
        }
    }

    fn sameRefs(have: []const FormulaRef, want: []const FormulaRef) bool {
        if (have.len != want.len) return false;
        for (have, want) |h, w| if (!h.eql(w)) return false;
        return true;
    }

    /// The step `formula.value`: the formula run on its own,
    /// reading what it references now; `result` bumped when its value
    /// changed.
    fn formulaStep(c: *gom.react.Ctx, f: *Formula) anyerror!void {
        const r: *Context = @alignCast(@fieldParentPtr("react", c.cx));
        _ = try c.get(c.self(), Formula, "inputs");
        r.ran.formulas += 1;
        if (r.on_loop.contains(c.self())) {
            if (f.fault == null) {
                f.fault = cycle;
                f.value = null;
                try c.set(Formula, "result", f.result +% 1);
            }
            return;
        }
        for (f.reads) |x| if (x.obj()) |o| {
            // Round a loop: no value (Excel: a circular reference).
            _ = c.get(o, Formula, "result") catch |err| {
                if (err != error.Cycle) return err;
                if (f.fault == null) {
                    f.fault = cycle;
                    f.value = null;
                    try c.set(Formula, "result", f.result +% 1);
                }
                return;
            };
        };
        f.fault = null;
        const got = try r.calc.compiled.run(r.calc, f, .{});
        const v: ?calc_.Value = if (got) |x| x.value else null;
        const sp: ?values.Spilled = if (got) |x| x.spill else null;
        if (sameValue(f.value, v) and sameSpill(f.spill, sp)) return;
        f.value = try r.keep(v);
        f.spill = if (sp) |x| blk: {
            const vals = try r.react.txns.al.alloc(calc_.Value, x.v.len);
            for (x.v, vals) |a, *b| b.* = (try r.keep(a)).?;
            break :blk .{ .rows = x.rows, .cols = x.cols, .vals = vals };
        } else null;
        try c.set(Formula, "result", f.result +% 1);
    }

    const cycle = "#CYCLE!";

    /// Every formula on a loop of reads (a strongly connected component
    /// of more than one, or one reading itself), into `on_loop`; a
    /// formula whose loop changed gets its `inputs` moved so it runs.
    /// Tarjan's algorithm, iterative.
    fn findLoops(r: *Context) Allocator.Error!void {
        const reg = sheet_model.registry();
        const keys = r.formulas.keys();
        const n = keys.len;
        const al = r.react.txns.al;
        var was = r.on_loop;
        defer was.deinit(al);
        r.on_loop = .empty;
        const index = try al.alloc(i32, n);
        defer al.free(index);
        const low = try al.alloc(i32, n);
        defer al.free(low);
        const on = try al.alloc(bool, n);
        defer al.free(on);
        @memset(index, -1);
        @memset(on, false);
        var stack: std.ArrayList(u32) = .empty;
        defer stack.deinit(al);
        var work: std.ArrayList(struct { v: u32, e: u32 }) = .empty;
        defer work.deinit(al);
        var next: i32 = 0;
        for (0..n) |root| {
            if (index[root] >= 0) continue;
            try work.append(al, .{ .v = @intCast(root), .e = 0 });
            index[root] = next;
            low[root] = next;
            next += 1;
            try stack.append(al, @intCast(root));
            on[root] = true;
            while (work.items.len > 0) {
                const top = &work.items[work.items.len - 1];
                const v = top.v;
                const reads = reg.partAs(Formula, keys[v]).?.reads;
                if (top.e < reads.len) {
                    const o = reads[top.e].obj();
                    top.e += 1;
                    const w = (r.formulas.getIndex(o orelse continue)) orelse continue;
                    if (index[w] < 0) {
                        index[w] = next;
                        low[w] = next;
                        next += 1;
                        try stack.append(al, @intCast(w));
                        on[w] = true;
                        try work.append(al, .{ .v = @intCast(w), .e = 0 });
                    } else if (on[w]) low[v] = @min(low[v], index[w]);
                    continue;
                }
                _ = work.pop();
                if (work.items.len > 0) {
                    const u = work.items[work.items.len - 1].v;
                    low[u] = @min(low[u], low[v]);
                }
                if (low[v] != index[v]) continue;
                // A component: popped to v.
                const start = std.mem.lastIndexOfScalar(u32, stack.items, v).?;
                const comp = stack.items[start..];
                const self_loop = comp.len == 1 and for (reads) |x| {
                    if (x.obj().?.eql(keys[v])) break true;
                } else false;
                if (comp.len > 1 or self_loop) for (comp) |w| try r.on_loop.put(al, keys[w], {});
                for (comp) |w| on[w] = false;
                stack.shrinkRetainingCapacity(start);
            }
        }
        // In or out of a loop since: run again.
        for (keys) |obj| {
            if (r.on_loop.contains(obj) == was.contains(obj)) continue;
            const f = reg.partAs(Formula, obj).?;
            r.react.set(obj, Formula, "inputs", f.inputs +% 1) catch |err| return oom(err);
        }
    }

    fn keep(r: *Context, v: ?calc_.Value) Allocator.Error!?calc_.Value {
        const x = v orelse return null;
        return switch (x) {
            .text => |t| .{ .text = try r.react.txns.al.dupe(u8, t) },
            else => x,
        };
    }

    fn sameSpill(a: ?sheet_model.Spill, b: ?values.Spilled) bool {
        const x = a orelse return b == null;
        const y = b orelse return false;
        if (x.rows != y.rows or x.cols != y.cols) return false;
        for (x.vals, y.v) |p, q| if (!sameValue(p, q)) return false;
        return true;
    }

    fn sameValue(a: ?calc_.Value, b: ?calc_.Value) bool {
        const x = a orelse return b == null;
        const y = b orelse return false;
        if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
        return switch (x) {
            .text => |t| std.mem.eql(u8, t, y.text),
            .err => |e| e == y.err,
            .bool => |v| v == y.bool,
            else => x.number().? == y.number().?,
        };
    }

    fn indexOf(r: *const Context, obj: Obj) usize {
        return obj.indexIn(r.objects.items).?;
    }

    fn sameObj(a: ?Obj, b: ?Obj) bool {
        if (a == null or b == null) return a == null and b == null;
        return a.?.eql(b.?);
    }

    fn sameSources(have: []const gom.Ref(SheetObj), want: []const usize, objs: []const Obj) bool {
        if (have.len != want.len) return false;
        for (have, want) |h, i| if (!h.eql(.of(objs[i]))) return false;
        return true;
    }

    /// The step `sheet.formulas`: sheet `s`'s cells taken and run
    /// (`Calc.syncSheet`); `values` bumped when any of them moved.
    fn sheetStep(c: *gom.react.Ctx, part: *SheetObj) anyerror!void {
        const r: *Context = @alignCast(@fieldParentPtr("react", c.cx));
        // Read what it depends on (declared; read for the record).
        _ = try c.get(c.self(), SheetObj, "edits");
        for (part.sources) |x| if (x.obj()) |o| {
            _ = try c.get(o, SheetObj, "values");
        };
        const s = r.indexOf(c.self());
        r.ran.sheets += 1;
        if (try r.calc.syncSheet(r.sheets, r.react.txns.al, @intCast(s)))
            try c.set(SheetObj, "values", part.values +% 1);
    }

    /// A sheet view's interest in sheet `si` (while it is shown).
    pub fn subscribe(r: *Context, si: usize) ?Sub {
        if (si >= r.objects.items.len) return null;
        return r.react.subscribe(r.objects.items[si], SheetObj, "values") catch null;
    }

    pub fn unsubscribe(r: *Context, sub: gom.react.Sub) void {
        r.react.unsubscribe(sub);
    }
};

/// The context as the model holds it: an address, nothing of what is
/// there.
pub const Held = opaque {
    pub fn of(cx: *Context) *Held {
        return @ptrCast(cx);
    }

    pub fn context(h: *Held) *Context {
        return @ptrCast(@alignCast(h));
    }
};
