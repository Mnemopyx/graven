//! A part's project's workbooks, read from their files and lent to the
//! part (`Model.workbooks`), for tools that open a part on its own (the
//! CLI, the GUI's tests): its links to sheets name them by the workbook's
//! project number (`workbookSheetId`). The GUI lends them itself, from the
//! project it has open.

const std = @import("std");
const layout = @import("graven_layout");
const project_ = @import("graven_project");
const Allocator = std.mem.Allocator;

/// The workbooks lent: each one's model, kept until `deinit`.
pub const Lent = struct {
    gpa: Allocator,
    opened: std.ArrayList(layout.history.Opened) = .empty,
    list: std.ArrayList(layout.model.Workbook) = .empty,
    names: std.ArrayList([]u8) = .empty,

    pub fn deinit(l: *Lent) void {
        for (l.opened.items) |*o| {
            o.model.deinit();
            o.history.deinit();
        }
        l.opened.deinit(l.gpa);
        l.list.deinit(l.gpa);
        for (l.names.items) |n| l.gpa.free(n);
        l.names.deinit(l.gpa);
    }
};

/// The workbooks of the project the part at `path` is in, lent to `m`
/// (none when it is in no project). A workbook that cannot be read is
/// left out (`skipped` counts them). `m` must not outlive the result.
pub fn lend(gpa: Allocator, io: std.Io, m: *layout.Model, path: []const u8, skipped: ?*usize) Allocator.Error!Lent {
    var l: Lent = .{ .gpa = gpa };
    errdefer l.deinit();
    const dir = project_.folderOf(gpa, io, path) orelse return l;
    defer gpa.free(dir);
    const pf = try std.fs.path.join(gpa, &.{ dir, project_.file_name });
    defer gpa.free(pf);
    const text = std.Io.Dir.cwd().readFileAlloc(io, pf, gpa, .limited(1 << 20)) catch return l;
    defer gpa.free(text);
    var p = project_.parse(gpa, text, null) catch return l;
    defer p.deinit();
    const me = std.fs.path.basename(path);
    try l.opened.ensureTotalCapacity(gpa, p.parts.items.len);
    for (p.parts.items) |pt| {
        if (pt.kind != .workbook or std.mem.eql(u8, std.fs.path.basename(pt.file), me)) continue;
        const wp = try std.fs.path.join(gpa, &.{ dir, pt.file });
        defer gpa.free(wp);
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, wp, gpa, .limited(1 << 30)) catch {
            if (skipped) |s| s.* += 1;
            continue;
        };
        defer gpa.free(bytes);
        const o = layout.history.openFile(gpa, bytes) catch {
            if (skipped) |s| s.* += 1;
            continue;
        };
        l.opened.appendAssumeCapacity(o);
        const name = try gpa.dupe(u8, std.fs.path.stem(pt.file));
        try l.names.append(gpa, name);
    }
    // Pointers taken once the list no longer grows.
    var k: usize = 0;
    for (p.parts.items) |pt| {
        if (pt.kind != .workbook or std.mem.eql(u8, std.fs.path.basename(pt.file), me)) continue;
        if (k >= l.opened.items.len or !std.mem.eql(u8, l.names.items[k], std.fs.path.stem(pt.file))) continue;
        try l.list.append(gpa, .{ .model = &l.opened.items[k].model, .number = pt.number, .name = l.names.items[k] });
        k += 1;
    }
    m.workbooks = l.list.items;
    m.syncSheets() catch {};
    return l;
}
