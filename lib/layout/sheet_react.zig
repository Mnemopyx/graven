//! The document's sheets on the reactive model (gom4z's `react` layer;
//! Mnemopyx, 2026-12-19: "getting Graven sheets onto the reactive
//! design"). Each sheet is an object whose `edits` is `$state`; the step
//! `sheet.formulas` applies its formulas through zliveval when it changes
//! (`Calc.syncSheet`), and when a sheet it names (`sources`: references
//! to the sheets its formulas read) changes its `values`. A model's sync
//! is one transaction: the sheets' edits set, then the safepoint pulls
//! what is subscribed (the document, which reads every sheet, and the
//! sheet views open).
//!
//! The zliveval program is still one for every sheet (`Calc`): it owns
//! the cell-level graph (which cell reads which); this layer the
//! sheet-level graph, which sheet's step runs and in what order.

const std = @import("std");
const Allocator = std.mem.Allocator;
const gom = @import("gom4z");
const space_list = @import("space_list.zig");
const model = @import("model.zig");
const calc_ = @import("graven_sheet").calc;

pub const Header = gom.Header;
pub const Sub = gom.react.Sub;
const SheetObj = space_list.Sheet;

pub const Runtime = struct {
    txns: gom.Txns,
    rt: gom.React,
    calc: *calc_.Calc,
    al: Allocator,
    /// The sheets as the last sync gave them (`step` reads them).
    sheets: []const *model.LegendSheet = &.{},
    /// Every sheet's object, by sheet index, as last tracked.
    objects: std.ArrayList(*Header) = .empty,
    /// The document's subscriptions (one per sheet): what drives the
    /// document's content reads every sheet.
    subs: std.ArrayList(gom.react.Sub) = .empty,
    /// Sheets whose step ran in the last sync (for the trace).
    ran: usize = 0,

    /// A runtime over `calc` (made in `al`, the model's arena; it must not
    /// move afterwards).
    pub fn make(al: Allocator, calc: *calc_.Calc) Allocator.Error!*Runtime {
        const r = try al.create(Runtime);
        r.* = .{ .txns = .{ .r = space_list.registry(), .al = al }, .rt = undefined, .calc = calc, .al = al };
        r.rt = .{ .r = space_list.registry(), .al = al, .txns = &r.txns };
        try r.rt.attach();
        r.rt.register(SheetObj) catch |e| return oom(e);
        _ = r.rt.step(.{
            .name = "sheet.formulas",
            .on = SheetObj,
            .reads = .{"edits"},
            .via = .{.{ "sources", SheetObj, "values" }},
            .writes = .{"values"},
            .run = step,
        }) catch |e| return oom(e);
        return r;
    }

    fn oom(e: anyerror) Allocator.Error {
        return if (e == error.OutOfMemory) error.OutOfMemory else @panic("sheet_react: the sheet step could not be registered");
    }

    /// Takes the sheets as they are now: one transaction, each sheet's
    /// `edits` set where its cells changed, its `sources` where the sheets
    /// its formulas name did; its end runs the steps that must.
    pub fn sync(r: *Runtime, sheets: []const *model.LegendSheet, al: Allocator) Allocator.Error!void {
        r.sheets = sheets;
        r.calc.begin(sheets);
        r.txns.begin();
        // Sheets taken in (the first sync: all of them; the calc is made
        // again, and this runtime with it, when sheets come or go).
        while (r.objects.items.len < sheets.len) {
            const obj = space_list.objectOf(.sheet, sheets[r.objects.items.len]);
            try r.objects.append(r.al, obj);
            try r.rt.track(obj);
            try r.subs.append(r.al, r.rt.subscribe(obj, SheetObj, "values") catch |e| return oom(e));
        }
        for (sheets, 0..) |_, s| {
            const obj = r.objects.items[s];
            const part = space_list.S.partAs(space_list.registry(), SheetObj, obj).?;
            const fp = r.calc.fingerprint(sheets, s);
            if (fp != part.edits) r.rt.set(obj, SheetObj, "edits", fp) catch |e| return oom(e);
        }
        r.ran = 0;
        r.txns.end();
        try r.calc.finish(sheets, al);
        // The sheets each one's formulas name now (formulas typed were
        // taken by the steps): references changed in a transaction of
        // their own, which wires the steps again (and runs them once).
        var src: std.ArrayList(usize) = .empty;
        defer src.deinit(r.al);
        var rewired = false;
        for (sheets, 0..) |_, s| {
            const obj = r.objects.items[s];
            const part = space_list.S.partAs(space_list.registry(), SheetObj, obj).?;
            try r.calc.sourcesOf(sheets, s, r.al, &src);
            if (sameSources(part.sources, src.items, r.objects.items)) continue;
            if (!rewired) r.txns.begin();
            rewired = true;
            const refs = try r.al.alloc(gom.Ref(SheetObj), src.items.len);
            for (src.items, refs) |i, *x| x.* = .{ .obj = r.objects.items[i] };
            part.sources = refs;
            try r.txns.rewired(obj);
        }
        if (rewired) r.txns.end();
        // What the step took is the sheet as it stands after reprinting
        // (formulas' texts printed again are new texts the calc has):
        // recorded without a write, as nothing is left to take.
        for (sheets, r.objects.items[0..sheets.len]) |_, obj| {
            const part = space_list.S.partAs(space_list.registry(), SheetObj, obj).?;
            part.edits = r.calc.fingerprint(sheets, indexOf(r, obj));
        }
    }

    fn indexOf(r: *const Runtime, obj: *Header) usize {
        return std.mem.indexOfScalar(*Header, r.objects.items, obj).?;
    }

    fn sameSources(have: []const gom.Ref(SheetObj), want: []const usize, objs: []const *Header) bool {
        if (have.len != want.len) return false;
        for (have, want) |h, i| if (h.obj != objs[i]) return false;
        return true;
    }

    /// The step `sheet.formulas`: sheet `s`'s cells taken and run
    /// (`Calc.syncSheet`); `values` bumped when any of them moved.
    fn step(c: *gom.react.Ctx, part: *SheetObj) anyerror!void {
        const r: *Runtime = @fieldParentPtr("rt", c.rt);
        // Read what it depends on (declared; read for the record).
        _ = try c.get(c.self(), SheetObj, "edits");
        for (part.sources) |x| if (x.obj) |o| {
            _ = try c.get(o, SheetObj, "values");
        };
        const s = r.indexOf(c.self());
        r.ran += 1;
        if (try r.calc.syncSheet(r.sheets, r.al, @intCast(s)))
            try c.set(SheetObj, "values", part.values +% 1);
    }

    /// A sheet view's interest in sheet `si` (while it is shown).
    pub fn subscribe(r: *Runtime, si: usize) ?Sub {
        if (si >= r.objects.items.len) return null;
        return r.rt.subscribe(r.objects.items[si], SheetObj, "values") catch null;
    }

    pub fn unsubscribe(r: *Runtime, sub: gom.react.Sub) void {
        r.rt.unsubscribe(sub);
    }
};
