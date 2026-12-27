//! Settings › Project: what the document says about itself (Mnemopyx,
//! 2026-12-21: file metadata, as Inkscape, FreeCAD and 3MF keep it):
//! title, description, authors, contributors, licence, keywords, and the
//! dates and Graven a save stamps. Each change is an undoable action
//! (`setMetadata`); 3MF exports carry them.

const std = @import("std");
const dvui = @import("dvui");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const layout = @import("graven_layout");
const controls = @import("controls.zig");
const title_bar = @import("../title_bar.zig");
const accepted = @import("../fields.zig");

const Metadata = layout.model.Metadata;

pub fn project() void {
    const saved = app.pushGroup("settings.project");
    defer app.popGroup(saved);
    if (!doc.part_open) {
        controls.note("Open a document to see and set what it says about itself.", 1);
        return;
    }
    const md = doc.state.model.metadata;
    const ar = dvui.currentWindow().arena();
    controls.heading("About this document", 2);
    if (row(app.asElement("settings.project.title"), md.title)) |t| set("title", t);
    if (row(app.asElement("settings.project.description"), md.description)) |t| set("description", t);
    if (row(app.asElement("settings.project.authors"), joined(ar, md.authors))) |t| setList("authors", t);
    if (row(app.asElement("settings.project.contributors"), joined(ar, md.contributors))) |t| setList("contributors", t);
    if (row(app.asElement("settings.project.keywords"), joined(ar, md.keywords))) |t| setList("keywords", t);
    controls.note("Separate several authors, contributors or keywords with semicolons.", 8);
    controls.heading("Licence", 9);
    if (row(app.asElement("settings.project.licence"), md.licence)) |t| set("licence", t);
    if (row(app.asElement("settings.project.licence-url"), md.licence_url)) |t| set("licence_url", t);
    controls.note("An SPDX identifier (CC-BY-4.0, MIT, CERN-OHL-S-2.0) names a licence anyone can look up; give a URL for any other.", 12);
    controls.heading("Saved", 13);
    var b1: [32]u8 = undefined;
    var b2: [32]u8 = undefined;
    fixed(app.asElement("settings.project.created"), if (md.created > 0) app.stamp(&b1, md.created, ':') else "Not saved yet");
    fixed(app.asElement("settings.project.last-saved"), if (md.modified > 0) app.stamp(&b2, md.modified, ':') else "Not saved yet");
    fixed(app.asElement("settings.project.saved-by"), if (md.application.len > 0) md.application else "—");
    controls.note("Stamped by each save (UTC). 3MF exports carry the title, authors (as Designer), description, licence and dates.", 17);
}

/// A text row: the new text when one is typed and accepted.
fn row(name: []const u8, value: []const u8) ?[]const u8 {
    var r = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, 0), .margin = .{ .y = 3 } });
    defer r.deinit();
    controls.rowName(name);
    return accepted.textField(@src(), value, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, 0) }, .{}, accepted.anyText);
}

fn fixed(name: []const u8, value: []const u8) void {
    var r = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, 0), .margin = .{ .y = 3 } });
    defer r.deinit();
    controls.rowName(name);
    dvui.labelNoFmt(@src(), value, .{}, .{ .gravity_y = 0.5, .id_extra = title_bar.nameId(name, 0) });
}

fn joined(ar: std.mem.Allocator, items: []const []const u8) []const u8 {
    return std.mem.join(ar, "; ", items) catch "";
}

fn set(comptime field: []const u8, text: []const u8) void {
    var md = doc.state.model.metadata;
    @field(md, field) = text;
    app.actV(.setMetadata, .{md});
}

/// `text` split at semicolons, each trimmed, empty ones left out.
fn setList(comptime field: []const u8, text: []const u8) void {
    const ar = dvui.currentWindow().arena();
    var out: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, text, ';');
    while (it.next()) |p| {
        const t = std.mem.trim(u8, p, " \t");
        if (t.len > 0) out.append(ar, t) catch return;
    }
    var md = doc.state.model.metadata;
    @field(md, field) = out.items;
    app.actV(.setMetadata, .{md});
}
