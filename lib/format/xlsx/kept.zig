//! What a worksheet holds that Graven does not yet handle, kept as a tree
//! of nodes so export writes it back (Mnemopyx, 2026-12-14: "Import then
//! export should preserve enough to be able to regenerate something
//! semantically equivalent to the original file"): conditional formats,
//! validations, hyperlinks, filters, sorting, protection, print setup,
//! page breaks, tables, comments.
//!
//! A node is an element: its name (no prefix), its attributes as text,
//! its text, its depth below the element kept (a flat list in document
//! order). Parts a worksheet points to are folded in, so nothing here
//! names a relationship: a hyperlink's `r:id` becomes `target` (its
//! address); a `tablePart` holds its table part's `table` element as its
//! child; the sheet's comments part becomes a `comments` node (written
//! back as the part, its drawing and a `legacyDrawing`); a drawing (its
//! charts and images) passes through unread, as blobs. The caller turns
//! the cell references in `sqref` and `ref` into what it keeps cells by.
//!
//! Left out: elements and attributes under another namespace's prefix
//! (`x14:`, `xr:uid`: their declarations are not kept), `extLst`,
//! printer settings.

const std = @import("std");
const Allocator = std.mem.Allocator;
const xml = @import("xml.zig");

pub const Attr = struct { name: []const u8, value: []const u8 };

pub const Node = struct {
    depth: u16 = 0,
    name: []const u8,
    attrs: []const Attr = &.{},
    text: []const u8 = "",

    pub fn get(n: Node, name: []const u8) ?[]const u8 {
        for (n.attrs) |at| if (std.mem.eql(u8, at.name, name)) return at.value;
        return null;
    }
};

/// The worksheet's elements kept, in the order the format sets for them
/// (CT_Worksheet's sequence); `mergeCells`, which Graven writes itself,
/// among them to place the others round it, and `legacyDrawing` where the
/// comments go.
pub const order = [_][]const u8{
    "sheetCalcPr",   "sheetProtection", "protectedRanges", "scenarios",     "autoFilter",  "sortState",
    "dataConsolidate", "customSheetViews", "mergeCells", "phoneticPr", "conditionalFormatting", "dataValidations",
    "hyperlinks",    "printOptions",    "pageMargins",     "pageSetup",     "headerFooter", "rowBreaks",
    "colBreaks",     "customProperties", "cellWatches",    "ignoredErrors", "smartTags",   "drawing", "legacyDrawing",
    "tableParts",
};

pub fn rank(name: []const u8) ?usize {
    const n = if (std.mem.eql(u8, name, "comments")) "legacyDrawing" else name;
    for (order, 0..) |o, i| if (std.mem.eql(u8, o, n)) return i;
    return null;
}

pub const merge_rank = 8;

comptime {
    std.debug.assert(std.mem.eql(u8, order[merge_rank], "mergeCells"));
}

/// A sheet part's relationships: id → (target path in the zip, type's
/// last word, external).
pub const Rel = struct { id: []const u8, target: []const u8, kind: []const u8, external: bool };

pub fn readRels(a: Allocator, data: []const u8, base: []const u8, resolve: *const fn (Allocator, []const u8, []const u8) Allocator.Error![]const u8) Allocator.Error![]const Rel {
    var out: std.ArrayList(Rel) = .empty;
    var r: xml.Reader = .init(data);
    while (r.next()) |t| switch (t) {
        .start => |st| if (std.mem.eql(u8, xml.local(st.name), "Relationship")) {
            const id = xml.attr(st.attrs, "Id") orelse continue;
            const tgt = try xml.decode(a, xml.attr(st.attrs, "Target") orelse continue);
            const ty = xml.attr(st.attrs, "Type") orelse "";
            const external = if (xml.attr(st.attrs, "TargetMode")) |m| std.mem.eql(u8, m, "External") else false;
            const kind = if (std.mem.lastIndexOfScalar(u8, ty, '/')) |s| ty[s + 1 ..] else ty;
            try out.append(a, .{ .id = id, .target = if (external) tgt else try resolve(a, base, tgt), .kind = kind, .external = external });
        },
        else => {},
    };
    return out.items;
}

fn relOf(rels: []const Rel, id: []const u8) ?Rel {
    for (rels) |x| if (std.mem.eql(u8, x.id, id)) return x;
    return null;
}

/// The attributes in `attrs`, decoded. Outside a whole part, prefixed
/// ones (`xr:uid`) are left out (their declarations are not kept); in
/// one (`whole`), all are kept, namespace declarations too. A
/// relationship (`r:id`, `r:embed`) goes to `rid`, its attribute's name
/// to `rid_name`.
fn attrList(a: Allocator, attrs: []const u8, rid: *?[]const u8, rid_name: *[]const u8, whole: bool) Allocator.Error![]const Attr {
    var out: std.ArrayList(Attr) = .empty;
    var i: usize = 0;
    while (i < attrs.len) {
        while (i < attrs.len and std.ascii.isWhitespace(attrs[i])) i += 1;
        const n0 = i;
        while (i < attrs.len and attrs[i] != '=' and !std.ascii.isWhitespace(attrs[i])) i += 1;
        const n = attrs[n0..i];
        while (i < attrs.len and (std.ascii.isWhitespace(attrs[i]) or attrs[i] == '=')) i += 1;
        if (i >= attrs.len) break;
        const q = attrs[i];
        if (q != '"' and q != '\'') break;
        const v0 = i + 1;
        const v1 = std.mem.indexOfScalarPos(u8, attrs, v0, q) orelse break;
        i = v1 + 1;
        if (n.len == 0) continue;
        if (std.mem.indexOfScalar(u8, n, ':')) |c| if (!std.mem.startsWith(u8, n, "xml:") and !std.mem.startsWith(u8, n, "xmlns")) {
            const l = n[c + 1 ..];
            if (std.mem.eql(u8, l, "id") or std.mem.eql(u8, l, "embed") or std.mem.eql(u8, l, "link")) {
                rid.* = attrs[v0..v1];
                rid_name.* = n;
                continue;
            }
            if (!whole) continue;
        };
        if (!whole and std.mem.startsWith(u8, n, "xmlns")) continue;
        try out.append(a, .{ .name = n, .value = try xml.decode(a, attrs[v0..v1]) });
    }
    return out.items;
}

/// The element just started (`st`) and everything in it, onto `out` at
/// `depth`. Outside a whole part (`whole`), prefixed elements and
/// `extLst` are skipped. `rels` the part's relationships; `ctx.part`
/// reads another part, `ctx.rels` its relationships, `ctx.dxfs` the
/// differential styles.
///
/// What a relationship points at is folded in as a `part` child, its
/// first: attributes `rel` (the attribute that named it, `r:id`), `kind`
/// (the relationship's type), `name` (the part's path); a table's root
/// element as its child, anything else (drawings, charts, images) as
/// `blob` children passed through unread. A hyperlink's address is its
/// `target`.
fn element(a: Allocator, r: *xml.Reader, st: anytype, depth: u16, out: *std.ArrayList(Node), rels: []const Rel, ctx: anytype, whole: bool) Allocator.Error!void {
    const name = st.name;
    if (!whole and (std.mem.indexOfScalar(u8, name, ':') != null or std.mem.eql(u8, name, "extLst"))) {
        if (!st.empty) r.skipElement();
        return;
    }
    var rid: ?[]const u8 = null;
    var rid_name: []const u8 = "r:id";
    var attrs = try attrList(a, st.attrs, &rid, &rid_name, whole);
    // A differential style (a conditional format's) folded in as a
    // `dxf` child, its first, in place of its index into the styles'.
    var dxf: ?[]const Node = null;
    if (!whole) for (attrs, 0..) |x, k| if (std.mem.eql(u8, x.name, "dxfId")) {
        const i = std.fmt.parseInt(usize, x.value, 10) catch break;
        if (i >= ctx.dxfs.len) break;
        dxf = ctx.dxfs[i];
        var less: std.ArrayList(Attr) = .empty;
        try less.appendSlice(a, attrs[0..k]);
        try less.appendSlice(a, attrs[k + 1 ..]);
        attrs = less.items;
        break;
    };
    const at = out.items.len;
    try out.append(a, .{ .depth = depth, .name = name, .attrs = attrs });
    if (dxf) |d| for (d) |x| {
        var y = x;
        y.depth += depth + 1;
        try out.append(a, y);
    };
    if (rid) |id| if (relOf(rels, id)) |rel| {
        if (rel.external) {
            var more: std.ArrayList(Attr) = .empty;
            try more.appendSlice(a, attrs);
            try more.append(a, .{ .name = "target", .value = rel.target });
            out.items[at].attrs = more.items;
        } else if (std.mem.eql(u8, rel.kind, "table")) {
            // A table: Graven reads it (a sheet feature), as nodes.
            const data = (try ctx.part(rel.target)) orelse return;
            try out.append(a, .{ .depth = depth + 1, .name = "part", .attrs = try a.dupe(Attr, &.{
                .{ .name = "rel", .value = rid_name },
                .{ .name = "kind", .value = rel.kind },
                .{ .name = "name", .value = rel.target },
            }) });
            try root(a, data, depth + 2, out, try ctx.relsOf(rel.target), ctx, true);
        } else {
            // Anything else (a drawing: its charts, images): not read
            // (Mnemopyx, 2026-12-14: "We don't want to get into
            // interpreting charts and images yet"), passed through as
            // blobs, the part and every file it reaches, by name.
            try out.append(a, .{ .depth = depth + 1, .name = "part", .attrs = try a.dupe(Attr, &.{
                .{ .name = "rel", .value = rid_name },
                .{ .name = "kind", .value = rel.kind },
                .{ .name = "name", .value = rel.target },
            }) });
            try blobs(a, rel.target, depth + 2, out, ctx);
        }
    };
    if (st.empty) return;
    var text: std.ArrayList(u8) = .empty;
    while (r.next()) |t| switch (t) {
        .start => |s| try element(a, r, s, depth + 1, out, rels, ctx, whole),
        .end => break,
        .text => |tx| try text.appendSlice(a, try xml.decode(a, tx)),
    };
    if (std.mem.trim(u8, text.items, " \t\r\n").len > 0 or (out.items.len == at + 1 and text.items.len > 0)) out.items[at].text = text.items;
}

/// Part `first` and every part its relationships reach (and their
/// relationship files) as `blob` nodes: `name` its path, `type` its
/// content type, `data` its bytes.
fn blobs(a: Allocator, first: []const u8, depth: u16, out: *std.ArrayList(Node), ctx: anytype) Allocator.Error!void {
    var todo: std.ArrayList([]const u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    try todo.append(a, first);
    while (todo.pop()) |name| {
        if (seen.contains(name)) continue;
        try seen.put(a, name, {});
        const data = (try ctx.part(name)) orelse continue;
        try out.append(a, .{ .depth = depth, .name = "blob", .attrs = try a.dupe(Attr, &.{
            .{ .name = "name", .value = name },
            .{ .name = "type", .value = ctx.contentType(name) },
            .{ .name = "data", .value = data },
        }) });
        const d = if (std.mem.lastIndexOfScalar(u8, name, '/')) |sl| name[0 .. sl + 1] else "";
        const rp = try std.fmt.allocPrint(a, "{s}_rels/{s}.rels", .{ d, name[d.len..] });
        if (seen.contains(rp)) continue;
        if (try ctx.part(rp)) |rd| {
            try seen.put(a, rp, {});
            try out.append(a, .{ .depth = depth, .name = "blob", .attrs = try a.dupe(Attr, &.{
                .{ .name = "name", .value = rp },
                .{ .name = "type", .value = "" },
                .{ .name = "data", .value = rd },
            }) });
            for (try ctx.relsOf(name)) |x| if (!x.external) try todo.append(a, x.target);
        }
    }
}

/// Part `data`'s root element onto `out` (`whole`: every name and
/// attribute as written, prefixes and declarations too).
fn root(a: Allocator, data: []const u8, depth: u16, out: *std.ArrayList(Node), rels: []const Rel, ctx: anytype, whole: bool) Allocator.Error!void {
    var r: xml.Reader = .init(data);
    while (r.next()) |t| switch (t) {
        .start => |st| {
            if (std.mem.startsWith(u8, st.name, "?") or std.mem.startsWith(u8, st.name, "!")) continue;
            try element(a, &r, .{ .name = if (whole) st.name else xml.local(st.name), .attrs = st.attrs, .empty = st.empty }, depth, out, rels, ctx, whole);
            return;
        },
        else => {},
    };
}

/// The styles part's differential styles (`<dxfs>`), each a `dxf`
/// subtree at depth 0.
pub fn dxfs(a: Allocator, styles: []const u8) Allocator.Error![]const []const Node {
    var out: std.ArrayList([]const Node) = .empty;
    var r: xml.Reader = .init(styles);
    var inside = false;
    const None = struct {
        dxfs: []const []const Node = &.{},
        pub fn part(_: @This(), _: []const u8) Allocator.Error!?[]const u8 {
            return null;
        }
        pub fn relsOf(_: @This(), _: []const u8) Allocator.Error![]const Rel {
            return &.{};
        }
        pub fn contentType(_: @This(), _: []const u8) []const u8 {
            return "";
        }
    };
    while (r.next()) |t| switch (t) {
        .start => |st| {
            const n = xml.local(st.name);
            if (std.mem.eql(u8, n, "dxfs")) {
                inside = !st.empty;
            } else if (inside and std.mem.eql(u8, n, "dxf")) {
                var one: std.ArrayList(Node) = .empty;
                try element(a, &r, .{ .name = n, .attrs = st.attrs, .empty = st.empty }, 0, &one, &.{}, None{}, false);
                try out.append(a, one.items);
            } else if (inside and !st.empty) r.skipElement();
        },
        .end => inside = false,
        .text => {},
    };
    return out.items;
}

/// Worksheet `data`'s elements kept (those in `order` but `mergeCells`
/// and `legacyDrawing`), then its comments, `rels` its relationships.
pub fn read(a: Allocator, data: []const u8, rels: []const Rel, ctx: anytype) Allocator.Error![]const Node {
    var out: std.ArrayList(Node) = .empty;
    var r: xml.Reader = .init(data);
    var depth: usize = 0;
    while (r.next()) |t| switch (t) {
        .start => |st| {
            const n = xml.local(st.name);
            if (depth == 1 and std.mem.indexOfScalar(u8, st.name, ':') == null and rank(n) != null and
                !std.mem.eql(u8, n, "mergeCells") and !std.mem.eql(u8, n, "legacyDrawing"))
            {
                try element(a, &r, .{ .name = n, .attrs = st.attrs, .empty = st.empty }, 0, &out, rels, ctx, false);
                continue;
            }
            if (!st.empty) depth += 1;
        },
        .end => depth -|= 1,
        .text => {},
    };
    for (rels) |rel| if (std.mem.eql(u8, rel.kind, "comments") and !rel.external) {
        if (try ctx.part(rel.target)) |c| try root(a, c, 0, &out, &.{}, ctx, false);
    };
    return out.items;
}

/// Nodes `nodes` (a whole subtree list, depths from that of the first)
/// as XML onto `out`; `root_ns` gives the first element the main
/// namespace (a part of its own). `rid` names each hyperlink's or table
/// part's relationship (by its index among the nodes), or null.
pub fn write(a: Allocator, out: *std.ArrayList(u8), nodes: []const Node, root_ns: bool, rid: anytype) Allocator.Error!void {
    var open: std.ArrayList([]const u8) = .empty;
    defer open.deinit(a);
    const base = if (nodes.len > 0) nodes[0].depth else 0;
    for (nodes, 0..) |n, i| {
        while (open.items.len > n.depth - base) try closeTag(a, out, open.pop().?);
        try out.print(a, "<{s}", .{n.name});
        if (root_ns and i == 0) try out.appendSlice(a, " xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"");
        for (n.attrs) |at| {
            if (std.mem.eql(u8, at.name, "target") and (std.mem.eql(u8, n.name, "hyperlink") or std.mem.indexOfScalar(u8, n.name, ':') != null)) continue;
            try out.print(a, " {s}=\"", .{at.name});
            try xml.escape(a, out, at.value);
            try out.append(a, '"');
        }
        if (try rid.of(i)) |x| try out.appendSlice(a, x);
        const has_children = i + 1 < nodes.len and nodes[i + 1].depth > n.depth;
        if (!has_children and n.text.len == 0) {
            try out.appendSlice(a, "/>");
            continue;
        }
        try out.append(a, '>');
        if (n.text.len > 0) try xml.escape(a, out, n.text);
        if (has_children) try open.append(a, n.name) else try closeTag(a, out, n.name);
    }
    while (open.pop()) |nm| try closeTag(a, out, nm);
}

fn closeTag(a: Allocator, out: *std.ArrayList(u8), name: []const u8) Allocator.Error!void {
    try out.print(a, "</{s}>", .{name});
}

/// The index after node `i`'s subtree.
pub fn end(nodes: []const Node, i: usize) usize {
    var j = i + 1;
    while (j < nodes.len and nodes[j].depth > nodes[i].depth) j += 1;
    return j;
}

/// A legacy (VML) drawing for comments at `refs`: Excel shows a comment
/// only with its shape there.
pub fn commentsVml(a: Allocator, out: *std.ArrayList(u8), refs: []const [2]u32) Allocator.Error!void {
    try out.appendSlice(a,
        \\<xml xmlns:v="urn:schemas-microsoft-com:vml" xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:x="urn:schemas-microsoft-com:office:excel"><o:shapelayout v:ext="edit"><o:idmap v:ext="edit" data="1"/></o:shapelayout><v:shapetype id="_x0000_t202" coordsize="21600,21600" o:spt="202" path="m,l,21600r21600,l21600,xe"><v:stroke joinstyle="miter"/><v:path gradientshapeok="t" o:connecttype="rect"/></v:shapetype>
    );
    for (refs, 0..) |rc, k| {
        try out.print(a,
            \\<v:shape id="_x0000_s{d}" type="#_x0000_t202" style="position:absolute;margin-left:59.25pt;margin-top:1.5pt;width:108pt;height:59.25pt;z-index:{d};visibility:hidden" fillcolor="#ffffe1" o:insetmode="auto"><v:fill color2="#ffffe1"/><v:shadow on="t" color="black" obscured="t"/><v:path o:connecttype="none"/><v:textbox style="mso-direction-alt:auto"><div style="text-align:left"></div></v:textbox><x:ClientData ObjectType="Note"><x:MoveWithCells/><x:SizeWithCells/><x:AutoFill>False</x:AutoFill><x:Row>{d}</x:Row><x:Column>{d}</x:Column></x:ClientData></v:shape>
        , .{ 1025 + k, k + 1, rc[0], rc[1] });
    }
    try out.appendSlice(a, "</xml>");
}

test "kept: a subtree written back" {
    const nodes = [_]Node{
        .{ .name = "conditionalFormatting", .attrs = &.{.{ .name = "sqref", .value = "B2:B4" }} },
        .{ .depth = 1, .name = "cfRule", .attrs = &.{ .{ .name = "type", .value = "cellIs" }, .{ .name = "operator", .value = "greaterThan" } } },
        .{ .depth = 2, .name = "formula", .text = "5" },
    };
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(std.testing.allocator);
    const None = struct {
        fn of(_: @This(), _: usize) Allocator.Error!?[]const u8 {
            return null;
        }
    };
    try write(std.testing.allocator, &out, &nodes, false, None{});
    try std.testing.expectEqualStrings("<conditionalFormatting sqref=\"B2:B4\"><cfRule type=\"cellIs\" operator=\"greaterThan\"><formula>5</formula></cfRule></conditionalFormatting>", out.items);
}
