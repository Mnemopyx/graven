//! The cell being typed in: the tool `enter` of the kit
//! (`lib/tools/sheet/enter.zig`, docs/tools.md) and its draft; this is the
//! window's side of it, and the one place an entry begins, goes on and
//! ends. The sheet has none of it until it is accepted, then as one step.

const std = @import("std");
const layout = @import("graven_layout");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const off_thread = @import("../off_thread.zig");
const redraw = @import("../redraw.zig");
const edit = @import("edit.zig");
const select = @import("select.zig");
const view = @import("view.zig");
const kit = @import("graven_tools").sheet;
const ObjectId = layout.model.ObjectId;

pub const Entry = struct {
    sheet: ObjectId,
    /// The document it is of.
    about: u64,
    draft: kit.Draft,
    session: kit.Session,

    pub fn text(e: *const Entry) []const u8 {
        return e.draft.text();
    }

    pub fn row(e: *const Entry) usize {
        return e.draft.cell[0];
    }

    pub fn col(e: *const Entry) usize {
        return e.draft.cell[1];
    }

    fn view_(e: *const Entry) ?kit.Session.View {
        const m = &doc.state.model;
        return .{ .of = m.sheets.items[m.sheetIndex(e.sheet) orelse return null], .rev = m.revision };
    }

    /// What is typed is a trial of the tool's.
    fn aim(e: *Entry) void {
        const v = e.view_() orelse return;
        e.session.aim(v, e.draft.answer(), 0);
        _ = e.session.tick(v);
        redraw.ask();
    }
};

var made: ?Entry = null;

/// The entry under way, of any sheet.
pub fn now() ?*const Entry {
    return current();
}

/// The entry under way in sheet `id`.
pub fn in(id: ObjectId) ?*const Entry {
    const e = current() orelse return null;
    return if (e.sheet == id) e else null;
}

fn current() ?*Entry {
    const e = if (made) |*x| x else return null;
    if (e.about == doc.doc_generation and e.view_() != null) return e;
    // Its sheet, or its document, is gone.
    end();
    return null;
}

/// Starts typing in the selected cell: with its text (F2, a click, the
/// input line), or afresh with `typed` (typing over it).
pub fn start(typed: ?[]const u8) void {
    if (edit.sheetReadOnly()) {
        app.tell("A built-in sheet is read-only: Make an editable copy in its properties to change it. ");
        return;
    }
    const sel = doc.sheet_sel;
    const si = doc.state.model.sheetIndex(sel.sheet) orelse return;
    end();
    const gpa = doc.state.gpa;
    made = .{
        .sheet = sel.sheet,
        .about = doc.doc_generation,
        .draft = .{ .gpa = gpa, .cell = .{ sel.row, sel.col }, .typed = typed != null },
        .session = .init(gpa, off_thread.host()),
    };
    made.?.session.choose(&kit.enter);
    set(typed orelse edit.selText(doc.state.model.sheets.items[si]));
    view.sheet_focus_for = 0;
    select.sheet_reveal = true;
}

/// What is typed is `text` now.
pub fn set(text: []const u8) void {
    const e = current() orelse return;
    e.draft.set(text) catch return;
    e.aim();
}

/// `text` typed after what there is.
pub fn add(text: []const u8) void {
    const e = current() orelse return;
    e.draft.pointed = null;
    e.draft.typing.appendSlice(e.draft.gpa, text) catch return;
    e.aim();
}

/// Whether a cell of sheet `id` pressed now is pointed at: its address
/// goes in the formula.
pub fn points(id: ObjectId) bool {
    const e = in(id) orelse return false;
    return e.draft.pointAt() != null;
}

/// The address of the block between cells `p` and `q` put in.
pub fn point(p: kit.Cell, q: kit.Cell) void {
    const e = current() orelse return;
    if (e.draft.point(p, q) catch false) shown(e);
}

/// Enter while a function's name is typed: it, and `(`, the entry going
/// on; whether there was one.
pub fn complete() bool {
    const e = current() orelse return false;
    if (!(e.draft.complete() catch false)) return false;
    shown(e);
    return true;
}

/// Its text changed by other means than its editor: shown there, the
/// caret at its end.
fn shown(e: *Entry) void {
    view.sheet_focus_for = 0;
    e.aim();
}

/// Accepted: the cell takes it, one step (none when it holds that
/// already).
pub fn accept() void {
    const e = current() orelse return;
    defer drop();
    const v = e.view_() orelse return;
    if (e.session.answer(v, e.draft.answer())) |why| return app.tell(why);
    switch (e.session.tick(v) orelse return) {
        .refused => |why| app.tell(why),
        .made => |m| {
            var x = m;
            defer x.drop();
            var b: edit.SheetBlock = .{ .a = x.arena.allocator(), .edits = .fromOwnedSlice(@constCast(x.edits)) };
            edit.commitBlock(e.sheet, &b, null) catch app.tell("The cell was not changed. ");
        },
    }
}

/// Dropped (escape): the cell keeps what it held.
pub fn drop() void {
    if (made == null) return;
    end();
    view.sheet_focus_for = 0;
    redraw.ask();
}

/// Once a frame: accepted when its sheet is left, for another view or
/// another sheet, as it is when another cell is chosen.
pub fn leave() void {
    const e = current() orelse return;
    const v = app.vl.views[app.vl.active];
    const id = e.sheet;
    if (v.kind == .sheet and v.target == @backingInt(id)) return;
    const steps = doc.hist.stepCount();
    accept();
    if (doc.hist.stepCount() == steps) return;
    // Worked in: its tab stays (`view_preview`).
    for (app.vl.views, 0..) |w, i| if (w.kind == .sheet and w.target == @backingInt(id)) {
        app.view_preview[i] = false;
    };
}

/// (At the end, before the host the session works on.)
pub fn end() void {
    if (made) |*e| {
        e.session.deinit();
        e.draft.deinit();
    }
    made = null;
}
