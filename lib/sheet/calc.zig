//! Sheet formulas: a cell of a number, length or angle column whose text
//! starts with `=` is a formula (zliveval's formula text, lenient: the
//! owner, 2026-12-11). Its names are other cells: `sheet.row.column`
//! (as sketches name them), or `row.column` in its own sheet; ranges
//! `a:b` cover the block between two cells of one sheet (`SUM(M3.Pitch:
//! M8.Pitch)`), their empty cells left out. Lengths and angles are in
//! base units (mm, degrees), as the document holds them.
//!
//! `Calc` keeps every value cell as a zliveval parameter of one program,
//! a formula as its assignment: a cell edited recomputes only what reads
//! it (dependent re-evaluation). It is derived, never saved: made again
//! when the sheets' shape (sheets, rows, columns) changes, and checked
//! against each cell's text, so a value read from a stale calc is never
//! used (`value` then evaluates the formula directly).

const std = @import("std");
const live = @import("zparades").zliveval;
const model = @import("model.zig");
const book = @import("book.zig");
const core = @import("graven_core");

const Allocator = std.mem.Allocator;
/// The sheets a calc covers: a document's, in order (formulas name
/// cells of any of them).
const Sheets = []const *const model.LegendSheet;
const Expr = live.Expr;
const Names = live.text.Names;
const PError = live.text.Error;

/// The functions a formula may call (for completion while typing).
pub const functions = live.text.functions;

/// Whether `text` is a formula: its first non-space character `=`.
pub fn isFormula(text: []const u8) bool {
    const t = std.mem.trimStart(u8, text, " ");
    return t.len > 1 and t[0] == '=';
}

fn oom(r: live.Error!void) Allocator.Error!void {
    r catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
}

/// Whether a column holds values a formula can give.
fn computed(ms: model.ColumnMeasure) bool {
    return switch (ms.kind) {
        .number, .length, .angle, .general => true,
        else => false,
    };
}

/// Whether grid cell `r`, `c` of `sh` is a calc's: a value cell
/// (`valueCell`) of a column a formula can give.
fn calcCell(sh: *const model.LegendSheet, r: usize, c: usize) bool {
    return computed(sh.gridFormat(c)) and sh.valueCell(r, c);
}

/// A cell by place: sheet index, grid row, grid column (A1 = 0, 0; Mnemopyx,
/// 2026-12-11: column A and row 1 are cells like any other).
pub const Place = book.Place;
pub const Value = live.Value;

/// What a formula reads as: its value, or the label of why it has none.
pub const Result = union(enum) {
    value: live.Value,
    fault: []const u8,
};

fn faultLabel(err: anyerror) []const u8 {
    return switch (err) {
        error.UnknownName => "#NAME?",
        error.Cycle => "#CYCLE!",
        error.TypeMismatch => "#VALUE!",
        else => "#ERROR!",
    };
}

/// Calcs made so far (`Calc.serial`).
var made: u64 = 0;

/// Every formula of a document's sheets as one zliveval program, its
/// references cells by ID through the sheets' grids (`book.zig`;
/// Mnemopyx, 2026-12-12). A formula is kept as bytecode in its cell
/// (`Cell.code`); its text is printed from it, so references follow
/// their cells as rows and columns are inserted and removed, in any
/// sheet, and a removed cell reads `#REF!`.
pub const Calc = struct {
    a: Allocator,
    b: live.Builder,
    p: live.Program,
    books: *book.Books,
    shape: u64 = 0,
    cells: std.ArrayList(Cell) = .empty,
    at: std.AutoHashMapUnmanaged(Place, u32) = .empty,
    /// The cells whose text or value the last sync that changed any
    /// changed (the controller's change list), and a count bumped with
    /// it: a view refreshes only these when the count moves, and all of
    /// them when the calc itself is another (made again).
    changed: std.ArrayList(Place) = .empty,
    generation: u64 = 0,
    /// A cell moved in this round of `syncSheet`s (`changed` started).
    round_moved: bool = false,
    /// Formulas outside the sheets: a document's bindings (Mnemopyx,
    /// 2026-12-13: any property may hold an expression), in the order
    /// last given to `bind`.
    bound: std.ArrayList(Bound) = .empty,
    bound_made: u32 = 0,
    /// Cells formulas name that are not the calc's own (a markup
    /// column's: a legend's text): their text as last given to the
    /// program, by reference, given again when it changes (`sync`).
    watched: std.AutoHashMapUnmanaged(live.Ref, ?[]const u8) = .empty,
    /// Which calc this is, among every one made in this run: a view
    /// tells one made again from the last by it.
    serial: u64 = 0,
    /// Arrays standing alone spilled over the cells beside their formula
    /// (Excel's dynamic arrays): each such cell's value, by place (the
    /// formula's own cell not among them).
    spill_vals: std.AutoHashMapUnmanaged(Place, live.Value) = .empty,
    /// Formulas (`cells` index) whose array found a cell in its way
    /// (`#SPILL!`).
    blocked: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// Each spilled cell's formula's cell; the spilled cells changed by
    /// the last `spillNodes`.
    spill_from: std.AutoHashMapUnmanaged(Place, Place) = .empty,
    spill_diff: std.ArrayList(Place) = .empty,
    /// Far corners of spills past their sheet's grid, for the document to
    /// grow it (`reach`) and sync again.
    grow: std.ArrayList(Place) = .empty,

    pub const Bound = struct {
        /// The text last taken (by identity, as for a cell).
        text: ?[]const u8 = null,
        param: ?live.ParamId = null,
        fault: ?[]const u8 = null,
        /// The formula (the document's binding's), and its bytecode set up
        /// to run on its own, made from its code as it was then.
        formula: ?*const model.Formula = null,
        snip: ?*Snippet = null,
        snip_code: []const u8 = "",
    };

    const Cell = struct {
        place: Place,
        /// The text last taken (null: none yet); compared by identity, as
        /// an edit always gives a cell new text.
        text: ?[]const u8 = null,
        /// A formula's parameter (its cell's reference).
        param: ?live.ParamId = null,
        fault: ?[]const u8 = null,
        /// Its value as last run (texts by content), to tell a change.
        last: ?live.Value = null,
    };

    fn same(a: ?live.Value, b: ?live.Value) bool {
        const x = a orelse return b == null;
        const y = b orelse return false;
        if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
        return switch (x) {
            .text => |t| std.mem.eql(u8, t, y.text),
            .num, .len, .ang => |v| v == y.number().?,
            .bool => |v| v == y.bool,
            .err => |e| e == y.err,
        };
    }

    /// A calc of sheets `m` as they are (their tracks given:
    /// `ensureTracks`), in `a` (the model's arena).
    pub fn make(a: Allocator, m: Sheets) Allocator.Error!*Calc {
        const c = try a.create(Calc);
        made += 1;
        c.* = .{ .a = a, .b = .init(a), .p = .init(a), .books = try book.Books.make(a, m), .shape = shapeOf(m), .serial = made };
        c.b.provider = c.books.provider();
        c.books.spill = &c.spill_vals;
        // A binding's `n`: the tile's sequence number, set per tile; its
        // `u`: the length its owner names so (a track's pitch).
        _ = c.b.number(seq_name);
        _ = c.b.length(u_name);
        for (m, 0..) |sh, si| {
            for (0..sh.gridCols()) |ci| {
                if (!computed(sh.gridFormat(ci))) continue;
                for (0..sh.gridRows()) |ri| {
                    if (!sh.valueCell(ri, ci)) continue;
                    const pl: Place = .{ .s = @intCast(si), .r = @intCast(ri), .c = @intCast(ci) };
                    try c.at.put(a, pl, @intCast(c.cells.items.len));
                    try c.cells.append(a, .{ .place = pl });
                }
            }
        }
        return c;
    }

    /// The shape of `m`'s sheets: what a calc's cells are placed by.
    pub fn shapeOf(m: Sheets) u64 {
        var h = std.hash.Wyhash.init(0x5ca1c);
        for (m) |sh| {
            h.update(std.mem.asBytes(&sh.id));
            h.update(sh.name);
            h.update(std.mem.asBytes(&sh.grid.items.len));
            for (0..sh.gridCols()) |ci| {
                h.update(sh.gridCell(0, ci));
                h.update(&.{ 0, @intFromEnum(sh.gridFormat(ci).kind) });
            }
            for ([_]model.LegendSheet.Axis{ .rows, .cols }) |ax| {
                const seq = sh.cells.table.axis(ax);
                h.update(std.mem.asBytes(&seq.len()));
                for (0..seq.len()) |k| h.update(std.mem.asBytes(&seq.at(@intCast(k))));
            }
            h.update(std.mem.asBytes(&sh.moves));
            for (0..sh.dataRows().len) |r| {
                h.update(sh.key(r));
                h.update(&.{0});
            }
            var mi = sh.eachMerge();
            var mh: u64 = 0;
            // In no order: summed, so the order does not matter.
            while (mi.next()) |g| mh +%= std.hash.Wyhash.hash(0, std.mem.asBytes(&g));
            h.update(std.mem.asBytes(&mh));
        }
        return h.final();
    }

    /// A cell's text; a cell a merge covers, empty.
    fn cellText(m: Sheets, pl: Place) []const u8 {
        const sh = m[pl.s];
        if (sh.covered(pl.r, pl.c)) return "";
        return sh.gridCell(pl.r, pl.c);
    }

    /// The formula of the sheet cell at `pl`, if it holds one.
    fn formulaAt(m: []const *model.LegendSheet, pl: Place) ?*model.Formula {
        return (m[pl.s].cellAt(pl.r, pl.c) orelse return null).formula();
    }

    /// Starts a round of per-sheet syncs (one transaction's).
    pub fn begin(c: *Calc, m: []const *model.LegendSheet) void {
        c.books.setOwn(m);
        c.round_moved = false;
    }

    /// Ends the round: every formula's text printed again with the
    /// addresses and names its references have now.
    pub fn finish(c: *Calc, m: []const *model.LegendSheet, al: Allocator) Allocator.Error!void {
        try c.reprint(m, al);
    }

    /// What identifies sheet `s`'s content as the calc last saw it: its
    /// cells' texts by identity (an edit always gives a cell new text),
    /// and which calc this is. Equal: nothing in it to take.
    pub fn fingerprint(c: *const Calc, m: []const *model.LegendSheet, s: usize) u64 {
        var h = std.hash.Wyhash.init(c.serial);
        const sh = m[s];
        for (0..sh.gridRows()) |r| for (0..sh.gridCols()) |col| {
            const t = sh.gridCell(r, col);
            h.update(std.mem.asBytes(&@intFromPtr(t.ptr)));
            h.update(std.mem.asBytes(&t.len));
        };
        return h.final();
    }

    /// The other sheets sheet `s`'s formulas name (by index), into `out`.
    pub fn sourcesOf(c: *const Calc, m: []const *model.LegendSheet, s: usize, al: Allocator, out: *std.ArrayList(usize)) Allocator.Error!void {
        out.clearRetainingCapacity();
        for (c.cells.items) |cell| {
            if (cell.place.s != s) continue;
            const sc = formulaAt(m, cell.place) orelse continue;
            for (sc.targets) |tg| {
                if (tg.kind == .dead) continue;
                const id = @intFromEnum(tg.sheet_id);
                for (m, 0..) |o, oi| if (oi != s and @intFromEnum(o.id) == id) {
                    if (std.mem.indexOfScalar(usize, out.items, oi) == null) try out.append(al, oi);
                };
            }
        }
    }

    /// Takes sheet `s`'s cells as they are now: a formula typed is parsed
    /// and kept as its program, a formula's program (loaded, or
    /// unchanged) taken as it is, values given to what reads them; then
    /// runs what they reach (in any sheet: the program is one). Returns
    /// whether anything of sheet `s` moved (a cell's text taken or value
    /// changed, or a cell another sheet watches given again), the cells
    /// added to `changed`. `al`: the sheets' allocator.
    pub fn syncSheet(c: *Calc, m: []const *model.LegendSheet, al: Allocator, s: u32) Allocator.Error!bool {
        c.books.live = m;
        var changed: std.ArrayList(u32) = .empty;
        defer changed.deinit(c.a);
        var parsed = false;
        for (c.cells.items, 0..) |*cell, i| {
            if (cell.place.s != s) continue;
            const t = cellText(m, cell.place);
            if (cell.text) |old| if (old.ptr == t.ptr and old.len == t.len) continue;
            cell.text = t;
            cell.fault = null;
            try c.books.content(cell.place, std.mem.trim(u8, t, " ").len > 0);
            try changed.append(c.a, @intCast(i));
            const sc = formulaAt(m, cell.place);
            const kept = if (sc) |x| x.kept() else false;
            if (kept or isFormula(t)) {
                c.books.setCurrent(cell.place.s);
                const prm = c.b.ref(try c.books.refAt(cell.place));
                cell.param = prm.id;
                if (try c.compile(prm, sc, t, kept, al, &cell.fault, noName)) parsed = true;
            } else {
                if (sc) |x| x.forget();
                if (cell.param) |q| {
                    try oom(c.b.paramOf(q).unassign());
                    cell.param = null;
                }
            }
        }
        // Cells no formula can be (text columns, titles, names): whether
        // they hold anything, as formulas reading them see it (a cell
        // typed there since the calc was made is read, not taken as
        // blank).
        {
            const sh = m[s];
            for (0..sh.gridRows()) |ri| for (0..sh.gridCols()) |ci| {
                const pl: Place = .{ .s = s, .r = @intCast(ri), .c = @intCast(ci) };
                if (c.at.contains(pl)) continue;
                try c.books.content(pl, std.mem.trim(u8, sh.gridCell(ri, ci), " ").len > 0);
            };
        }
        if (parsed) try c.books.keep(m, al);
        c.p.lower(&c.b) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        // Values are the formulas' own (each its node on the reactive
        // model, `Snippet`): nothing is run here.
        if (changed.items.len > 0 and !c.round_moved) {
            c.changed.clearRetainingCapacity();
            c.round_moved = true;
            c.generation += 1;
        }
        for (changed.items) |i| try c.changed.append(c.a, c.cells.items[i].place);
        return changed.items.len > 0;
    }

    /// Arrays standing alone (formulas' `spill`, from their nodes) spread
    /// over the cells below and right of their formula's (blocked by a
    /// cell with something in it: `#SPILL!`). Returns whether any spilled
    /// cell changed (`spill_diff`: the formulas reading them run again).
    pub fn spillNodes(c: *Calc, m: []const *model.LegendSheet) Allocator.Error!bool {
        var vals: std.AutoHashMapUnmanaged(Place, live.Value) = .empty;
        c.blocked.clearRetainingCapacity();
        c.grow.clearRetainingCapacity();
        c.spill_from.clearRetainingCapacity();
        for (c.cells.items, 0..) |cell, i| {
            const f = formulaAt(m, cell.place) orelse continue;
            const sp = f.spill orelse continue;
            const a = cell.place;
            const sh = m[a.s];
            var ok = true;
            for (0..sp.rows) |r| for (0..sp.cols) |cc| {
                if (r == 0 and cc == 0) continue;
                const pl: Place = .{ .s = a.s, .r = @intCast(a.r + r), .c = @intCast(a.c + cc) };
                // Past the grid: grown for it (`grow`), then shown.
                if (pl.r >= sh.gridRows() or pl.c >= sh.gridCols()) {
                    try c.grow.append(c.a, pl);
                    continue;
                }
                if (std.mem.trim(u8, cellText(m, pl), " ").len > 0 or vals.contains(pl)) ok = false;
            };
            if (!ok) {
                try c.blocked.put(c.a, @intCast(i), {});
                continue;
            }
            for (0..sp.rows) |r| for (0..sp.cols) |cc| {
                if (r == 0 and cc == 0) continue;
                const pl: Place = .{ .s = a.s, .r = @intCast(a.r + r), .c = @intCast(a.c + cc) };
                if (pl.r >= sh.gridRows() or pl.c >= sh.gridCols()) continue;
                const v = sp.at(r, cc).?;
                try vals.put(c.a, pl, if (v == .text) .{ .text = try c.a.dupe(u8, v.text) } else v);
                try c.spill_from.put(c.a, pl, a);
            };
        }
        // What changed: cells spilled over now or no longer.
        c.spill_diff.clearRetainingCapacity();
        var it = vals.iterator();
        while (it.next()) |e| {
            const old = c.spill_vals.get(e.key_ptr.*);
            if (old == null or !same(old, e.value_ptr.*)) try c.spill_diff.append(c.a, e.key_ptr.*);
        }
        var ot = c.spill_vals.keyIterator();
        while (ot.next()) |k| if (!vals.contains(k.*)) try c.spill_diff.append(c.a, k.*);
        c.spill_vals = vals;
        for (c.spill_diff.items) |pl| {
            const t = cellText(m, pl);
            try c.books.content(pl, vals.contains(pl) or std.mem.trim(u8, t, " ").len > 0);
        }
        if (c.spill_diff.items.len > 0) c.generation += 1;
        return c.spill_diff.items.len > 0;
    }

    /// The rows and columns the array formula at `pl` spills over (null:
    /// it is not an array by itself, or its way is blocked).
    pub fn spillSize(c: *Calc, pl: Place) ?[2]u32 {
        const i = c.at.get(pl) orelse return null;
        if (c.blocked.contains(i)) return null;
        const f = (c.books.sheets[pl.s].cellAt(pl.r, pl.c) orelse return null).formula() orelse return null;
        const sp = f.spill orelse return null;
        return .{ sp.rows, sp.cols };
    }

    /// The value spilled into cell `pl` by an array beside it, if any.
    pub fn spilledAt(c: *const Calc, pl: Place) ?live.Value {
        return c.spill_vals.get(pl);
    }

    /// Formula `t` (or `sc`'s kept program, `kept`) made the expression
    /// of `prm`: one typed is parsed, and `sc` (if any) keeps its program
    /// and its references' targets and places in the text. Returns
    /// whether one was parsed (ranges named may need keeping); a fault
    /// goes in `fault`, `prm` then unassigned.
    fn compile(c: *Calc, prm: live.Param, sc: ?*model.Formula, t: []const u8, kept: bool, al: Allocator, fault: *?[]const u8, find: Find) Allocator.Error!bool {
        var parsed = false;
        var noted: std.ArrayList(@import("cells/root.zig").refs.Noted) = .empty;
        if (!kept) {
            c.books.book.noted = &noted;
            c.books.book.noted_from = @intFromPtr(t.ptr);
        }
        const got: PError!live.Expr = if (kept) c.b.loadExpr(try c.withHandles(sc.?)) catch |err| switch (err) {
            error.BadProgram => error.Syntax,
            else => |e| e,
        } else live.text.parse(&c.b, t, .{ .ctx = undefined, .find = find, .unit = litUnit }, null);
        c.books.book.noted = null;
        const e = c.b.spilled(got catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            c.b.err = null;
            fault.* = faultLabel(err);
            try oom(prm.unassign());
            if (sc) |x| x.forget();
            return parsed;
        });
        // Kept as its program and its references' places in the
        // text, even when it cannot run now (a cycle).
        if (!kept) if (sc) |x| {
            var out: std.ArrayList(u8) = .empty;
            try c.b.saveExpr(al, e, &out);
            // Its references kept as targets, the code naming
            // them by index.
            var handles: Handles = .{ .a = c.a };
            _ = live.Builder.mapExprRefs(out.items, &handles, Handles.index) catch {};
            if (handles.oom) return error.OutOfMemory;
            const spans = try al.alloc(model.RefSpan, noted.items.len);
            for (noted.items, spans) |n, *sp| sp.* = .{ .at = n.at, .len = n.len, .target = try handles.add(n.ref), .flags = @bitCast(n.flags) };
            const targets = try al.alloc(model.RefTarget, handles.list.items.len);
            for (handles.list.items, targets) |h, *tg| tg.* = try c.books.targetOf(h);
            x.code = out.items;
            x.targets = targets;
            x.spans = spans;
            x.printed = x.source;
            x.unit = if (c.b.unitOf(e)) |u| u.symbol else null;
            parsed = true;
        };
        prm.reassign(e) catch |err| {
            if (err == error.OutOfMemory) return error.OutOfMemory;
            c.b.err = null;
            fault.* = faultLabel(err);
            try oom(prm.unassign());
            return parsed;
        };
        if (sc) |x| for (x.targets) |tg| if (tg.kind == .cell) {
            const r = try c.books.handleOf(tg);
            const pl = c.books.placeOf(r) orelse continue;
            if (c.at.get(pl) == null) _ = try c.watched.getOrPutValue(c.a, r, null);
        };
        return parsed;
    }

    /// The watched cells (`watched`) whose text changed given to the
    /// program again.
    /// Only sheet `s`'s; whether any was given.
    fn giveWatched(c: *Calc, m: []const *model.LegendSheet, s: u32) Allocator.Error!bool {
        var any = false;
        var it = c.watched.iterator();
        while (it.next()) |w| {
            const pl = c.books.placeOf(w.key_ptr.*) orelse continue;
            if (pl.s >= m.len or pl.s != s) continue;
            const t = cellText(m, pl);
            if (w.value_ptr.*) |old| if (old.ptr == t.ptr and old.len == t.len) continue;
            w.value_ptr.* = t;
            any = true;
            const v = book.valueOf(m[pl.s], pl.r, pl.c, t);
            c.p.setRef(&c.b, w.key_ptr.*, v) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        }
        return any;
    }

    /// Takes formulas outside the sheets (`formulas`, a document's
    /// bindings, in order; `bind` again whenever one changes or the list
    /// does): each kept as its program with references by ID, as a
    /// cell's is, its text printed again with current names; then runs
    /// what they reach. They name no sheet of their own: an address must
    /// name its sheet (`Dims.B2`), or a cell be named (`Mine.M3.Pitch`).
    /// Their results: `boundValue`, faults `bound.items[k].fault`.
    pub fn bind(c: *Calc, formulas: []const *model.Formula, al: Allocator) Allocator.Error!void {
        if (c.bound.items.len != formulas.len) {
            for (c.bound.items) |bd| if (bd.param) |q| try oom(c.b.paramOf(q).unassign());
            c.bound.clearRetainingCapacity();
            try c.bound.appendNTimes(c.a, .{}, formulas.len);
        }
        var any = false;
        var parsed = false;
        for (formulas, c.bound.items) |f, *bd| bd.formula = f;
        for (formulas, c.bound.items) |f, *bd| {
            const t = f.source;
            if (bd.text) |old| if (old.ptr == t.ptr and old.len == t.len) continue;
            bd.text = t;
            bd.fault = null;
            any = true;
            const prm = if (bd.param) |q| c.b.paramOf(q) else blk: {
                c.bound_made += 1;
                const p = c.b.param(try std.fmt.allocPrint(c.a, "bound {d}", .{c.bound_made}));
                bd.param = p.id;
                break :blk p;
            };
            c.books.book.current = 0;
            const kept = f.kept();
            if (!kept and !isFormula(t)) {
                f.forget();
                bd.fault = "#NAME?";
                try oom(prm.unassign());
                continue;
            }
            if (try c.compile(prm, f, t, kept, al, &bd.fault, seqName)) parsed = true;
        }
        if (!any) return;
        if (parsed) {
            // Ranges a binding names for the first time are not kept
            // (no sheet of the document's own holds them yet).
            c.books.new_ranges.clearRetainingCapacity();
        }
        c.p.lower(&c.b) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        c.p.run() catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        for (formulas, c.bound.items) |f, *bd| {
            c.books.book.current = 0;
            if (try c.reprintOne(f, al)) |t| bd.text = t;
        }
    }

    /// Where the one cell formula `f` names is now, when the formula is
    /// that reference alone (`=Legends.K30.Top`, `= Dims.B2`): a typed
    /// value can go into it. Null for anything else.
    pub fn onlyCell(c: *Calc, f: *const model.Formula) ?Place {
        if (!f.kept() or f.targets.len != 1 or f.spans.len != 1) return null;
        const t = f.targets[0];
        if (t.kind != .cell) return null;
        const sp = f.spans[0];
        const text = f.source;
        if (sp.at + sp.len > text.len) return null;
        const before = std.mem.trim(u8, text[0..sp.at], " ");
        const after = std.mem.trim(u8, text[sp.at + sp.len ..], " ");
        if (!std.mem.eql(u8, before, "=") or after.len != 0) return null;
        const r = c.books.handleOf(t) catch return null;
        return c.books.placeOf(r);
    }

    /// Binding `k`'s result now (null: none, or a fault): its bytecode run
    /// on its own (`Snippet`), reading the cells and formulas' values as
    /// they are.
    pub fn boundValue(c: *const Calc, k: usize) ?live.Value {
        const s = @constCast(c).boundSnippet(k) orelse return null;
        return s.run() catch null;
    }

    /// Binding `k`'s bytecode set up to run on its own (made again when
    /// its code changed); null for none, or a fault.
    fn boundSnippet(c: *const Calc, k: usize) ?*Snippet {
        if (k >= c.bound.items.len) return null;
        const cm = @constCast(c);
        const bd = &cm.bound.items[k];
        if (bd.fault != null) return null;
        const f = bd.formula orelse return null;
        if (bd.snip) |s| if (bd.snip_code.ptr != f.code.ptr or bd.snip_code.len != f.code.len) {
            s.deinit();
            bd.snip = null;
        };
        if (bd.snip == null) {
            bd.snip = (cm.snippetFor(c.a, f) catch return null) orelse return null;
            bd.snip_code = f.code;
        }
        return bd.snip.?;
    }

    /// Every formula's references printed again in its text: the
    /// addresses and names their cells have now (`#REF!` for one
    /// removed), the rest of the text as typed. A text that changes is
    /// written into its cell, and taken as printed.
    fn reprint(c: *Calc, m: []const *model.LegendSheet, al: Allocator) Allocator.Error!void {
        for (c.cells.items) |*cell| {
            const sc = formulaAt(m, cell.place) orelse continue;
            c.books.setCurrent(cell.place.s);
            if (try c.reprintOne(sc, al)) |t| cell.text = t;
        }
    }

    /// Kept formula `sc`'s references printed again (see `reprint`): its
    /// new text, or null where it is unchanged (or not kept).
    fn reprintOne(c: *Calc, sc: *model.Formula, al: Allocator) Allocator.Error!?[]const u8 {
        if (!sc.kept() or sc.spans.len == 0) return null;
        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(c.a);
        var spans: std.ArrayList(model.RefSpan) = .empty;
        defer spans.deinit(c.a);
        var from: usize = 0;
        for (sc.spans) |sp| {
            if (sp.at < from or sp.at + sp.len > sc.source.len or sp.target >= sc.targets.len) break;
            try out.appendSlice(c.a, sc.source[from..sp.at]);
            const at = out.items.len;
            try c.books.book.printRef(try c.books.handleOf(sc.targets[sp.target]), @bitCast(sp.flags), &out, c.a);
            try spans.append(c.a, .{ .at = @intCast(at), .len = @intCast(out.items.len - at), .target = sp.target, .flags = sp.flags });
            from = sp.at + sp.len;
        }
        if (spans.items.len != sc.spans.len) return null;
        try out.appendSlice(c.a, sc.source[from..]);
        if (std.mem.eql(u8, out.items, sc.source)) return null;
        sc.source = try al.dupe(u8, out.items);
        sc.spans = try al.dupe(model.RefSpan, spans.items);
        sc.printed = sc.source;
        return sc.source;
    }

    /// The formula at `pl`, kept as its program, set up to run on its
    /// own (`Snippet`), its references this calc's; null where the cell
    /// holds no kept formula, or its code cannot be loaded.
    pub fn snippet(c: *Calc, gpa: Allocator, m: []const *model.LegendSheet, pl: Place) Allocator.Error!?*Snippet {
        return c.snippetFor(gpa, formulaAt(m, pl) orelse return null);
    }

    /// `snippet` for formula `f`.
    pub fn snippetFor(c: *Calc, gpa: Allocator, f: *const model.Formula) Allocator.Error!?*Snippet {
        if (!f.kept()) return null;
        const code = try c.withHandles(f);
        const s = try gpa.create(Snippet);
        errdefer gpa.destroy(s);
        s.* = .{ .gpa = gpa, .arena = .init(gpa), .b = undefined, .p = undefined, .pv = c.books.provider() };
        errdefer s.arena.deinit();
        const al = s.arena.allocator();
        s.b = .init(al);
        s.b.provider = s.pv;
        s.p = .init(al);
        const e = s.b.spilled(s.b.loadExpr(code) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                s.arena.deinit();
                gpa.destroy(s);
                return null;
            },
        });
        const prm = s.b.param("formula");
        s.prm = prm.id;
        prm.reassign(e) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                s.arena.deinit();
                gpa.destroy(s);
                return null;
            },
        };
        s.p.lower(&s.b) catch |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        return s;
    }

    /// The formulas whose cells formula `f` reads: a cell it names, or
    /// one in a range it names (into `out`, each once).
    pub fn upstream(c: *Calc, m: []const *model.LegendSheet, f: *const model.Formula, gpa: Allocator, out: *std.ArrayList(model.FormulaRef)) Allocator.Error!void {
        out.clearRetainingCapacity();
        const pv = c.books.provider();
        var cells: std.ArrayList(live.Ref) = .empty;
        defer cells.deinit(gpa);
        for (f.targets) |tg| {
            if (tg.kind == .dead) continue;
            const h = try c.books.handleOf(tg);
            cells.clearRetainingCapacity();
            if (pv.isRange(h)) try pv.items(h, &cells, gpa) else try cells.append(gpa, h);
            for (cells.items) |x| {
                var pl = c.books.placeOf(x) orelse continue;
                if (pl.s >= m.len) continue;
                // A spilled cell: its array's formula.
                if (c.spill_from.get(pl)) |anchor| pl = anchor;
                const cell = m[pl.s].cellAt(pl.r, pl.c) orelse continue;
                const g = switch (cell.content) {
                    .formula => |g| g,
                    else => continue,
                };
                if (g.get(model.registry()) == f) continue;
                for (out.items) |o| {
                    if (o.eql(g)) break;
                } else try out.append(gpa, g);
            }
        }
    }

    /// A kept formula's code with its references, kept as target
    /// indices, turned into this build's references (in `c.a`).
    pub fn withHandles(c: *Calc, sc: *const model.Formula) Allocator.Error![]const u8 {
        const bytes = try c.a.dupe(u8, sc.code);
        const Ctx = struct {
            c: *Calc,
            targets: []const model.RefTarget,
            oom: bool = false,
            fn f(x: *@This(), r: live.Ref) ?live.Ref {
                const i = @intFromEnum(r);
                const t: model.RefTarget = if (i < x.targets.len) x.targets[@intCast(i)] else .{};
                return x.c.books.handleOf(t) catch {
                    x.oom = true;
                    return null;
                };
            }
        };
        var cx: Ctx = .{ .c = c, .targets = sc.targets };
        _ = live.Builder.mapExprRefs(bytes, &cx, Ctx.f) catch return "";
        if (cx.oom) return error.OutOfMemory;
        return bytes;
    }

    /// A formula's references while its code is kept: each distinct one
    /// given an index (what the code holds instead).
    const Handles = struct {
        a: Allocator,
        list: std.ArrayList(live.Ref) = .empty,
        oom: bool = false,

        fn add(h: *Handles, r: live.Ref) Allocator.Error!u32 {
            if (std.mem.indexOfScalar(live.Ref, h.list.items, r)) |i| return @intCast(i);
            try h.list.append(h.a, r);
            return @intCast(h.list.items.len - 1);
        }

        fn index(h: *Handles, r: live.Ref) ?live.Ref {
            const i = h.add(r) catch {
                h.oom = true;
                return null;
            };
            return @enumFromInt(i);
        }
    };

    fn noName(_: *anyopaque, _: *live.Builder, _: []const u8) PError!?Expr {
        return null;
    }

    const Find = *const fn (ctx: *anyopaque, b: *live.Builder, name: []const u8) PError!?Expr;

    /// The parameter a binding's `n` reads (a name no cell reference or
    /// function can have).
    const seq_name = "#n";

    /// The parameter a binding's `u` reads.
    const u_name = "#u";

    /// The parameter a binding's `em` reads.
    const em_name = "#em";

    /// A binding's names: `n`, the sequence number of the tile it is
    /// evaluated for (`boundFor`); `u`, the length its owner names so
    /// (Mnemopyx 2026-12-20: u is not a unit but a reference to a value in
    /// the track; scaling it is a formula's work), `boundIn`.
    fn seqName(_: *anyopaque, b: *live.Builder, name: []const u8) PError!?Expr {
        if (std.mem.eql(u8, name, "n")) return b.number(seq_name).value();
        if (std.mem.eql(u8, name, "u")) return b.length(u_name).value();
        // Its owner's text size (em, as u: a value the formula scales).
        if (std.mem.eql(u8, name, "em")) return b.length(em_name).value();
        return null;
    }

    /// The names a binding is evaluated with (see `seqName`): null, not
    /// given (a formula reading it gets #NUM!).
    pub const Scope = struct { n: ?f64 = null, u: ?f64 = null, em: ?f64 = null };

    /// Binding `k`'s result with its `n` set to `n` (a tile's sequence
    /// number): run again for that value (only what reads `n`).
    pub fn boundFor(c: *Calc, k: usize, n: f64) ?live.Value {
        return c.boundIn(k, .{ .n = n });
    }

    /// Binding `k`'s result with its names set as `scope` says.
    pub fn boundIn(c: *Calc, k: usize, scope: Scope) ?live.Value {
        if (k >= c.bound.items.len) return null;
        const s = c.boundSnippet(k) orelse return null;
        if (scope.n) |n| s.p.setValue(s.b.number(seq_name), .{ .num = n }) catch return null;
        s.p.setValue(s.b.length(u_name), .{ .len = scope.u orelse std.math.nan(f64) }) catch {};
        s.p.setValue(s.b.length(em_name), .{ .len = scope.em orelse std.math.nan(f64) }) catch {};
        return s.run() catch null;
    }

    /// What the cell at `pl` reads as, if this calc took its text `text`:
    /// its formula's own value (the formula's node on the reactive model,
    /// `Formula.value`), else the one program's.
    fn result(c: *Calc, pl: Place, text: []const u8) ?Result {
        const i = c.at.get(pl) orelse return null;
        const cell = c.cells.items[i];
        const t = cell.text orelse return null;
        if (t.ptr != text.ptr or t.len != text.len) return null;
        if (cell.fault) |f| return .{ .fault = f };
        if (c.blocked.contains(i)) return .{ .fault = "#SPILL!" };
        if (pl.s < c.books.sheets.len) if (c.books.sheets[pl.s].cellAt(pl.r, pl.c)) |sc| if (sc.formula()) |f| {
            if (f.fault) |x| return .{ .fault = x };
            if (f.value) |v| return .{ .value = v };
        };
        return c.programResult(pl);
    }

    /// What the one program gives the cell at `pl` (as `result`, without
    /// the formula's own value).
    pub fn programResult(c: *Calc, pl: Place) ?Result {
        const i = c.at.get(pl) orelse return null;
        const cell = c.cells.items[i];
        if (cell.fault) |f| return .{ .fault = f };
        if (c.blocked.contains(i)) return .{ .fault = "#SPILL!" };
        const q = cell.param orelse return null;
        const v = c.p.of(c.b.paramOf(q)) orelse return null;
        return .{ .value = v };
    }
};

/// One formula's zliveval bytecode run in a context of its own (Mnemopyx,
/// 2026-12-20: "snippets of liveval bytecode representing formulas to run
/// in a lightweight context to calculate cell values ... tie it into the
/// reactive system"): a builder and a program holding that formula alone.
/// What it references is read through the provider each run: a cell's
/// value as its sheet holds it, a formula's result as last given. The
/// reactive model runs one per formula (a step), reading upstream cells.
pub const Snippet = struct {
    gpa: Allocator,
    arena: std.heap.ArenaAllocator,
    b: live.Builder,
    p: live.Program,
    pv: live.Provider,
    prm: live.ParamId = undefined,

    pub fn deinit(s: *Snippet) void {
        const gpa = s.gpa;
        s.arena.deinit();
        gpa.destroy(s);
    }

    /// The cells it reads directly, into `out` (ranges are read whole as
    /// it runs).
    pub fn reads(s: *const Snippet, gpa: Allocator, out: *std.ArrayList(live.Ref)) Allocator.Error!void {
        var it = s.b.ref_params.keyIterator();
        while (it.next()) |r| try out.append(gpa, r.*);
    }

    /// Runs it with what its references hold now: its value (null: it
    /// cannot run, a cycle).
    pub fn run(s: *Snippet) Allocator.Error!?live.Value {
        var it = s.b.ref_params.keyIterator();
        while (it.next()) |r| s.p.setRef(&s.b, r.*, s.pv.read(r.*)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        s.p.runAll() catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        return s.p.of(s.b.paramOf(s.prm));
    }

    /// Its array as last run, if it stands alone (spills).
    pub fn spill(s: *const Snippet) ?live.Spilled {
        return s.p.spillOf(@constCast(&s.b).paramOf(s.prm));
    }
};

/// Tracks made for the cells formulas' addresses name past a sheet's
/// grid (`B30` past the last row), as a spreadsheet's cells exist
/// everywhere: a reference then holds the cell by ID like any other, and
/// a row added there later is that cell's (`LegendSheet.reach`). Formulas
/// typed since the last sync only (kept programs name cells that have
/// tracks).
pub fn growForFormulas(m: []const *model.LegendSheet, al: Allocator) Allocator.Error!void {
    // The texts first: growing a sheet adds rows and columns.
    var texts: std.ArrayList(struct { usize, []const u8 }) = .empty;
    defer texts.deinit(al);
    for (m, 0..) |sh, si| {
        var it = sh.eachCell();
        while (it.next()) |e| {
            if (e.row >= sh.grid.items.len) continue;
            const f = e.cell.formula() orelse continue;
            if (f.kept()) continue;
            try texts.append(al, .{ si, f.source });
        }
    }
    for (texts.items) |x| try growFor(m, x[0], x[1], al);
}

fn growFor(m: []const *model.LegendSheet, own: usize, text: []const u8, al: Allocator) Allocator.Error!void {
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch == '"') {
            i = if (std.mem.indexOfScalarPos(u8, text, i + 1, '"')) |k| k + 1 else text.len;
            continue;
        }
        if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '.' or ch == '$')) {
            i += 1;
            continue;
        }
        var j = i;
        while (j < text.len and (std.ascii.isAlphanumeric(text[j]) or text[j] == '_' or text[j] == '.' or text[j] == '$')) j += 1;
        const tok = text[i..j];
        i = j;
        if (j < text.len and text[j] == '(') continue;
        var sheet = own;
        var at = tok;
        if (std.mem.indexOfScalar(u8, tok, '.')) |d| {
            if (std.mem.indexOfScalarPos(u8, tok, d + 1, '.') != null) continue;
            sheet = for (m, 0..) |o, oi| {
                if (model.namePartIs(o.name, tok[0..d])) break oi;
            } else continue;
            at = tok[d + 1 ..];
        }
        var bare: [16]u8 = undefined;
        var n: usize = 0;
        for (at) |x| if (x != '$') {
            if (n == bare.len) break;
            bare[n] = x;
            n += 1;
        };
        const ad = splitAddress(bare[0..n]) orelse continue;
        try m[sheet].reach(al, ad.row, ad.col);
    }
}

/// Whether `pl` is past its sheet's grid: an empty cell, as a
/// spreadsheet's are everywhere (it reads as 0).
fn pastGrid(m: Sheets, pl: Place) bool {
    const sh = m[pl.s];
    return pl.r >= sh.gridRows() or pl.c >= sh.gridCols();
}

/// The cell at spreadsheet address `text` (`B3`: letters for the column,
/// then the row's number) in sheet `sheet` (index): A1 the grid's first
/// cell, as in any spreadsheet. A cell past the grid is one too (empty).
pub fn address(m: Sheets, sheet: u32, text: []const u8) ?Place {
    _ = m;
    var i: usize = 0;
    var col: usize = 0;
    while (i < text.len and std.ascii.isUpper(text[i])) : (i += 1) col = col * 26 + (text[i] - 'A' + 1);
    if (i == 0 or i == text.len or i > 3) return null;
    const row = std.fmt.parseInt(u32, text[i..], 10) catch return null;
    if (row < 1 or row > 1_048_576) return null;
    return .{ .s = sheet, .r = row - 1, .c = @intCast(col - 1) };
}

/// The cell a formula in sheet `sheet` (index) names: `sheet.row.column`
/// or `row.column` (see `Model.cellNamed`).
fn placeOf(m: Sheets, sheet: u32, name: []const u8) ?Place {
    if (model.cellNamed(m, name)) |c| return .{ .s = @intCast(c.index), .r = @intCast(c.row + 1), .c = @intCast(c.col + 1) };
    if (address(m, sheet, name)) |pl| return pl;
    var it = std.mem.splitScalar(u8, name, '.');
    const rp = it.next() orelse return null;
    const cp = it.next() orelse return null;
    if (it.next() != null) return null;
    const sh = m[sheet].*;
    const row = for (0..sh.dataRows().len) |i| {
        if (model.namePartIs(sh.key(i), rp)) break i;
    } else {
        // `sheet.B3`: another sheet's cell by address.
        for (m, 0..) |o, oi| if (model.namePartIs(o.name, rp)) return address(m, @intCast(oi), cp);
        return null;
    };
    const col = for (0..sh.columnCount()) |i| { const cn = sh.titleCell(i);
        if (model.titlePartIs(cn.text(), cp)) break i;
    } else return null;
    return .{ .s = sheet, .r = @intCast(row + 1), .c = @intCast(col + 1) };
}

/// What formula cell (`sheet` index, grid `row`, `col`) reads as: from `m`'s
/// calc when it took the cell's text, else evaluated here (formulas it
/// names evaluated in turn, a loop of them a cycle).
pub fn resultOf(m: Sheets, calc: ?*Calc, sheet: usize, row: usize, col: usize, buf: []u8) Result {
    const pl: Place = .{ .s = @intCast(sheet), .r = @intCast(row), .c = @intCast(col) };
    const text = Calc.cellText(m, pl);
    if (calc) |c| if (c.result(pl, text)) |r| return r;
    return direct(m, pl, buf);
}

const Direct = struct {
    m: Sheets,
    sheet: u32,
    depth: u32,
    items: [256]Expr = undefined,

    fn cell(x: *Direct, b: *live.Builder, pl: Place) PError!?Expr {
        if (pastGrid(x.m, pl)) return b.num(0);
        const sh = x.m[pl.s].*;
        const ms = sh.gridFormat(pl.c);
        if (!calcCell(&sh, pl.r, pl.c)) return null;
        const t = std.mem.trim(u8, Calc.cellText(x.m, pl), " ");
        if (isFormula(t)) {
            if (x.depth >= 32) return error.Cycle;
            var inner: Direct = .{ .m = x.m, .sheet = pl.s, .depth = x.depth + 1 };
            return try live.text.parse(b, t, .{ .ctx = &inner, .find = find, .range = range, .unit = litUnit }, null);
        }
        if (t.len == 0) return b.num(0);
        if (ms.value(t)) |v| return b.num(v);
        return if (ms.kind == .general) b.text(t) else error.TypeMismatch;
    }

    fn find(p: *anyopaque, b: *live.Builder, name: []const u8) PError!?Expr {
        const x: *Direct = @ptrCast(@alignCast(p));
        return x.cell(b, placeOf(x.m, x.sheet, name) orelse return null);
    }

    fn range(p: *anyopaque, b: *live.Builder, from: []const u8, to: []const u8) PError!?[]const Expr {
        const x: *Direct = @ptrCast(@alignCast(p));
        const f = placeOf(x.m, x.sheet, from) orelse return null;
        const t = placeOf(x.m, x.sheet, to) orelse return null;
        if (f.s != t.s) return null;
        var n: usize = 0;
        for (@min(f.r, t.r)..@max(f.r, t.r) + 1) |r| for (@min(f.c, t.c)..@max(f.c, t.c) + 1) |col| {
            const pl: Place = .{ .s = f.s, .r = @intCast(r), .c = @intCast(col) };
            if (std.mem.trim(u8, Calc.cellText(x.m, pl), " ").len == 0) continue;
            const e = (try x.cell(b, pl)) orelse continue;
            if (n == x.items.len) return error.TypeMismatch;
            x.items[n] = e;
            n += 1;
        };
        return x.items[0..n];
    }
};

fn direct(m: Sheets, pl: Place, buf: []u8) Result {
    var mem: [32 * 1024]u8 = undefined;
    var fba = std.heap.BufferFirstAllocator.init(&mem, std.heap.page_allocator);
    const a = fba.allocator();
    var b: live.Builder = .init(a);
    defer b.deinit();
    var x: Direct = .{ .m = m, .sheet = pl.s, .depth = 0 };
    const e = live.text.parse(&b, Calc.cellText(m, pl), .{ .ctx = &x, .find = Direct.find, .range = Direct.range, .unit = litUnit }, null) catch |err| return .{ .fault = faultLabel(err) };
    var p = b.evaluate(a, &.{}) catch |err| return .{ .fault = faultLabel(err) };
    defer p.deinit();
    const v = p.get(e) orelse return .{ .fault = "#ERROR!" };
    return .{ .value = switch (v) {
        .text => |s| blk: {
            const n = @min(s.len, buf.len);
            @memcpy(buf[0..n], s[0..n]);
            break :blk .{ .text = buf[0..n] };
        },
        else => v,
    } };
}

pub const litUnit = model.litUnit;

/// A formula cell's result as the sheet shows it: a number in its
/// column's unit, text, TRUE/FALSE, or an error's label.
pub fn shown(m: Sheets, calc: ?*Calc, sheet: usize, row: usize, col: usize, buf: []u8) []const u8 {
    var tb: [128]u8 = undefined;
    const r = resultOf(m, calc, sheet, row, col, &tb);
    const v = switch (r) {
        .fault => |f| return f,
        .value => |v| v,
    };
    // A length or an angle its formula keeps a unit for, in a column of
    // no unit: in that unit, written after it.
    const ms = m[sheet].gridFormat(col);
    if (ms.kind == .general or ms.kind == .number) if (m[sheet].cellAt(row, col)) |sc| if (sc.formula()) |f| if (f.unit) |sym| switch (v) {
        .len, .ang => |x| if (litUnit(sym)) |u| {
            return std.fmt.bufPrint(buf, "{d} {s}", .{ @round(x / u.base * 1e9) / 1e9, sym }) catch "";
        },
        else => {},
    };
    return showValue(m, sheet, col, v, buf);
}

/// Value `v` as column `col` of `sheet` shows it.
pub fn showValue(m: Sheets, sheet: usize, col: usize, v: live.Value, buf: []u8) []const u8 {
    const ms = m[sheet].gridFormat(col);
    return switch (v) {
        .err => |e| e.label(),
        .bool => |t| if (t) "TRUE" else "FALSE",
        .text => |s| std.fmt.bufPrint(buf, "{s}", .{s}) catch s,
        .num, .len, .ang => |x| blk: {
            const shownv = if (ms.kind == .number or ms.kind == .general) x else x / ms.base();
            break :blk std.fmt.bufPrint(buf, "{d}", .{@round(shownv * 1e9) / 1e9}) catch "";
        },
    };
}

/// Formula `text` copied `dr` rows and `dc` columns away (fill, paste):
/// each address in it moved with it, as a spreadsheet moves relative
/// references, its `$` parts kept (`$A1` keeps its column, `A$1` its
/// row, `$A$1` both); one moved off the sheet's top or left becomes
/// `#REF!`. Another sheet's addresses (`Mine.B3`) move too. Text in
/// quotes and names (`M3.Pitch`, `SUM`) stay. Text that is not a formula
/// is returned as it is. The copy is parsed again where it lands (its
/// references found there: Mnemopyx, 2026-12-12).
pub fn shiftRefs(al: Allocator, text: []const u8, dr: i64, dc: i64) Allocator.Error![]const u8 {
    if (!isFormula(text) or (dr == 0 and dc == 0)) return text;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch == '"') {
            const end = if (std.mem.indexOfScalarPos(u8, text, i + 1, '"')) |k| k + 1 else text.len;
            try out.appendSlice(al, text[i..end]);
            i = end;
            continue;
        }
        const wordc = struct {
            fn f(x: u8) bool {
                return std.ascii.isAlphanumeric(x) or x == '_' or x == '.' or x == '$';
            }
        }.f;
        if (!wordc(ch)) {
            try out.append(al, ch);
            i += 1;
            continue;
        }
        var j = i;
        while (j < text.len and wordc(text[j])) j += 1;
        const tok = text[i..j];
        i = j;
        // A function's name (followed by a bracket) is no address.
        const call = j < text.len and text[j] == '(';
        // `Sheet.B3`: the part after the sheet's name; `Row.Col` names
        // and `Sheet.Row.Col` stay.
        var head: []const u8 = "";
        var at = tok;
        if (std.mem.lastIndexOfScalar(u8, tok, '.')) |d| {
            head = tok[0 .. d + 1];
            at = tok[d + 1 ..];
            if (std.mem.indexOfScalar(u8, head[0..d], '.') != null) at = "";
        }
        const ad = if (call) null else dollarAddress(at);
        if (ad) |x| {
            const r = if (x.abs_row) @as(i64, x.row) else @as(i64, x.row) + dr;
            const c = if (x.abs_col) @as(i64, x.col) else @as(i64, x.col) + dc;
            if (r < 0 or c < 0) {
                try out.appendSlice(al, "#REF!");
            } else {
                try out.appendSlice(al, head);
                if (x.abs_col) try out.append(al, '$');
                try appendLetters(al, &out, @intCast(c));
                if (x.abs_row) try out.append(al, '$');
                try out.print(al, "{d}", .{r + 1});
            }
        } else try out.appendSlice(al, tok);
    }
    return out.items;
}

/// `$B$3`-style: grid row and column, which parts are absolute.
fn dollarAddress(tok: []const u8) ?struct { row: u32, col: u32, abs_col: bool, abs_row: bool } {
    var i: usize = 0;
    const abs_col = i < tok.len and tok[i] == '$';
    if (abs_col) i += 1;
    const c0 = i;
    var col: u32 = 0;
    while (i < tok.len and std.ascii.isUpper(tok[i])) : (i += 1) col = col * 26 + (tok[i] - 'A' + 1);
    if (i == c0 or i - c0 > 3) return null;
    const abs_row = i < tok.len and tok[i] == '$';
    if (abs_row) i += 1;
    if (i == tok.len) return null;
    for (tok[i..]) |d| if (!std.ascii.isDigit(d)) return null;
    const row = std.fmt.parseInt(u32, tok[i..], 10) catch return null;
    if (row < 1) return null;
    return .{ .row = row - 1, .col = col - 1, .abs_col = abs_col, .abs_row = abs_row };
}

/// `B3` as grid row and column (2, 1); null for anything else.
/// Formula `text` after a row (`col` false) or column inserted at grid
/// row or column `at` (A1 = 0, 0; `by` 1) or removed there (`by` -1): each
/// address at or past it moved with its cell, as a spreadsheet keeps its
/// references (Mnemopyx, 2026-12-12). An address of a removed cell is
/// `#REF!`, unless it ends a range (`A1:A5` with row 5 removed: `A1:A4`)
/// or begins one (the cells after it move up into its place). Text in
/// quotes and names stay; text that is not a formula is returned as it is.
pub fn adjustRefs(al: Allocator, text: []const u8, col: bool, at: usize, by: i2) Allocator.Error![]const u8 {
    if (!isFormula(text)) return text;
    var out: std.ArrayList(u8) = .empty;
    var changed = false;
    var i: usize = 0;
    while (i < text.len) {
        const ch = text[i];
        if (ch == '"') {
            const end = if (std.mem.indexOfScalarPos(u8, text, i + 1, '"')) |k| k + 1 else text.len;
            try out.appendSlice(al, text[i..end]);
            i = end;
            continue;
        }
        if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '.')) {
            try out.append(al, ch);
            i += 1;
            continue;
        }
        var j = i;
        while (j < text.len and (std.ascii.isAlphanumeric(text[j]) or text[j] == '_' or text[j] == '.')) j += 1;
        const tok = text[i..j];
        const call = j < text.len and text[j] == '(';
        if (!call and std.mem.indexOfScalar(u8, tok, '.') == null) if (splitAddress(tok)) |ad| {
            var r: i64 = ad.row;
            var c: i64 = ad.col;
            const idx = if (col) &c else &r;
            const a: i64 = @intCast(at);
            var gone = false;
            if (by > 0) {
                if (idx.* >= a) idx.* += 1;
            } else if (idx.* > a) {
                idx.* -= 1;
            } else if (idx.* == a) {
                const ends_range = i > 0 and text[i - 1] == ':';
                const begins_range = j < text.len and text[j] == ':';
                if (ends_range) idx.* -= 1 else if (!begins_range) gone = true;
            }
            if (gone or r < 0 or c < 0) {
                try out.appendSlice(al, "#REF!");
            } else {
                try appendLetters(al, &out, @intCast(c));
                try out.print(al, "{d}", .{r + 1});
            }
            if (gone or r != ad.row or c != ad.col) changed = true;
            i = j;
            continue;
        };
        try out.appendSlice(al, tok);
        i = j;
    }
    return if (changed) out.items else text;
}

test "rows and columns inserted and removed: the addresses follow their cells" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const al = a.allocator();
    try std.testing.expectEqualStrings("=A1+A4", try adjustRefs(al, "=A1+A3", false, 1, 1));
    try std.testing.expectEqualStrings("=SUM(A2:A6)", try adjustRefs(al, "=SUM(A2:A5)", false, 2, 1));
    try std.testing.expectEqualStrings("=SUM(A2:A4)", try adjustRefs(al, "=SUM(A2:A5)", false, 4, -1));
    try std.testing.expectEqualStrings("=#REF!+B2", try adjustRefs(al, "=A2+C2", true, 0, -1));
    try std.testing.expectEqualStrings("=C1&\"B1\"", try adjustRefs(al, "=B1&\"B1\"", true, 1, 1));
    try std.testing.expectEqualStrings("plain B1", try adjustRefs(al, "plain B1", true, 0, 1));
}

fn splitAddress(tok: []const u8) ?struct { row: u32, col: u32 } {
    var i: usize = 0;
    var col: u32 = 0;
    while (i < tok.len and std.ascii.isUpper(tok[i])) : (i += 1) col = col * 26 + (tok[i] - 'A' + 1);
    if (i == 0 or i > 3 or i == tok.len) return null;
    for (tok[i..]) |d| if (!std.ascii.isDigit(d)) return null;
    const row = std.fmt.parseInt(u32, tok[i..], 10) catch return null;
    if (row < 1) return null;
    return .{ .row = row - 1, .col = col - 1 };
}

fn appendLetters(al: Allocator, out: *std.ArrayList(u8), col: usize) Allocator.Error!void {
    var buf: [8]u8 = undefined;
    var k: usize = buf.len;
    var n = col + 1;
    while (n > 0) {
        n -= 1;
        k -= 1;
        buf[k] = 'A' + @as(u8, @intCast(n % 26));
        n /= 26;
    }
    try out.appendSlice(al, buf[k..]);
}

test "a formula filled or pasted elsewhere: its addresses move with it" {
    var a = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer a.deinit();
    const al = a.allocator();
    try std.testing.expectEqualStrings("=A2*2", try shiftRefs(al, "=A1*2", 1, 0));
    try std.testing.expectEqualStrings("=SUM(B2:B4)+M3.Pitch", try shiftRefs(al, "=SUM(A2:A4)+M3.Pitch", 0, 1));
    try std.testing.expectEqualStrings("=#REF!+\"A1\"", try shiftRefs(al, "=A1+\"A1\"", -1, 0));
    try std.testing.expectEqualStrings("=AA1", try shiftRefs(al, "=Z1", 0, 1));
    try std.testing.expectEqualStrings("plain A1", try shiftRefs(al, "plain A1", 1, 1));
    try std.testing.expectEqualStrings("=$A2+B$1+$C$3+Mine.C4", try shiftRefs(al, "=$A1+A$1+$C$3+Mine.B3", 1, 1));
}
