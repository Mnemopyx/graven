//! Tracks of tiles, read from a layout file (Mnemopyx, 2026-12-14: the
//! ribbon "a sequence of tiles on a track"; runtime-configurable,
//! data-driven UI, so extensions reach the same UI features as the
//! compiled app and users can arrange their tools).
//!
//! A layout (TOML; Graven's own is `apps/gui/ribbons/default.toml`, its
//! format said there) has named tracks (`[ribbon]`) and view
//! configurations (`[view]`), each a list of tiles in order: a tile by
//! its name, "|" a gap, "~" a spacer, "@name" a provider, "+name" a named
//! track spliced in. A tile's own properties are in its `[tile."<name>"]`
//! table, kept here as plain values: what they name (an action, an icon,
//! a drop) means something only to the view that draws them.

const std = @import("std");
const toml = @import("graven_format_toml");

pub const Tile = struct {
    pub const Kind = enum {
        /// A key running an action.
        key,
        /// A gap between groups.
        gap,
        /// Space taking what is left of the row.
        spacer,
        /// Tiles the application supplies as it runs (`name` names them).
        provider,
    };

    kind: Kind = .key,
    /// Its name: for a key, its action's id (its own when it has
    /// variants); for a provider, the provider's; for a gap or spacer,
    /// made from the tile before it. Its identity in a live sequence.
    name: []const u8 = "",
    /// Its icon by name, and another icon set's by name.
    icon: ?[]const u8 = null,
    entypo: ?[]const u8 = null,
    /// The argument its action runs with.
    arg: i32 = 0,
    /// The pull-down or strip its ▾ opens, and what the ▾ passes on.
    drop: ?[]const u8 = null,
    drop_arg: i32 = 0,
    /// The drop panel the key itself opens.
    panel: ?[]const u8 = null,
    /// The action whose key it shows, when not its own's.
    key_action: ?[]const u8 = null,
    /// The argument whose key `key_action` shows.
    key_arg: i32 = 0,
    /// An element whose label is its tooltip (its own label in the `{}`).
    tip: ?[]const u8 = null,
    /// The query giving its state as the application runs (its name
    /// when not given).
    state: ?[]const u8 = null,
    /// The actions it stands for, one shown at a time; empty: its own.
    variants: []const []const u8 = &.{},
    /// Each variant's icon by name: its own tile's (null: none).
    variant_icons: []const ?[]const u8 = &.{},
};

pub const Track = struct {
    name: []const u8,
    tiles: []const Tile,
};

pub const Layout = struct {
    arena: std.heap.ArenaAllocator,
    /// Named tracks, and the views' configurations (named tracks spliced
    /// in).
    tracks: []const Track = &.{},
    views: []const Track = &.{},

    pub const Problem = struct { line: usize = 0, message: []const u8 = "" };

    /// Reads layout `text`. What it cannot read as a layout (a list that
    /// is not one, a track it does not have) is passed over and said in
    /// `problems`, so a layout from elsewhere never stops the interface.
    pub fn parse(gpa: std.mem.Allocator, text: []const u8, problems: ?*std.ArrayList([]const u8)) !Layout {
        var l: Layout = .{ .arena = .init(gpa) };
        errdefer l.arena.deinit();
        const a = l.arena.allocator();
        var diag: toml.Diagnostic = .{};
        var d = toml.parse(a, text, &diag) catch |err| {
            if (problems) |p| try p.append(gpa, try std.fmt.allocPrint(gpa, "line {d}: {s}", .{ diag.line, diag.message }));
            return err;
        };
        defer d.deinit();
        var r: Reader = .{ .a = a, .gpa = gpa, .d = &d, .problems = problems };
        var ts: std.ArrayList(Track) = .empty;
        for (d.entries.items) |e| if (std.mem.startsWith(u8, e.key, "ribbon.")) {
            try ts.append(a, .{ .name = try a.dupe(u8, e.key["ribbon.".len..]), .tiles = try r.tilesOf(e, &.{}) });
        };
        l.tracks = try ts.toOwnedSlice(a);
        var vs: std.ArrayList(Track) = .empty;
        for (d.entries.items) |e| if (std.mem.startsWith(u8, e.key, "view.")) {
            try vs.append(a, .{ .name = try a.dupe(u8, e.key["view.".len..]), .tiles = try r.tilesOf(e, l.tracks) });
        };
        l.views = try vs.toOwnedSlice(a);
        return l;
    }

    pub fn deinit(l: *Layout) void {
        l.arena.deinit();
        l.* = undefined;
    }

    /// View configuration `name`.
    pub fn view(l: *const Layout, name: []const u8) ?*const Track {
        for (l.views) |*v| if (std.mem.eql(u8, v.name, name)) return v;
        return null;
    }
};

const Reader = struct {
    a: std.mem.Allocator,
    gpa: std.mem.Allocator,
    d: *const toml.Doc,
    problems: ?*std.ArrayList([]const u8),

    fn say(r: *Reader, comptime f: []const u8, args: anytype) !void {
        const p = r.problems orelse return;
        try p.append(r.gpa, try std.fmt.allocPrint(r.gpa, f, args));
    }

    fn tilesOf(r: *Reader, e: toml.Entry, named: []const Track) ![]const Tile {
        const list = switch (e.value) {
            .array => |xs| xs,
            else => {
                try r.say("{s} is not a list of tiles", .{e.key});
                return &.{};
            },
        };
        var tiles: std.ArrayList(Tile) = .empty;
        for (list) |v| {
            const name = switch (v) {
                .string => |s| s,
                else => continue,
            };
            if (name.len > 1 and name[0] == '+') {
                const t = for (named) |t| {
                    if (std.mem.eql(u8, t.name, name[1..])) break t;
                } else {
                    try r.say("{s}: no track \"{s}\"", .{ e.key, name[1..] });
                    continue;
                };
                try tiles.appendSlice(r.a, t.tiles);
                continue;
            }
            try tiles.append(r.a, try r.tileNamed(name));
        }
        // Gaps and spacers by where they stand: after the tile before.
        for (tiles.items, 0..) |*t, i| if (t.kind == .gap or t.kind == .spacer) {
            const before = if (i > 0) tiles.items[i - 1].name else "";
            t.name = try std.fmt.allocPrint(r.a, "{s}{s}", .{ if (t.kind == .gap) "|" else "~", before });
        };
        return tiles.toOwnedSlice(r.a);
    }

    fn get(r: *Reader, name: []const u8, key: []const u8) ?toml.Value {
        var kb: [256]u8 = undefined;
        const k = std.fmt.bufPrint(&kb, "tile.\"{s}\".{s}", .{ name, key }) catch return null;
        return r.d.get(k);
    }

    fn str(r: *Reader, name: []const u8, key: []const u8) !?[]const u8 {
        const v = r.get(name, key) orelse return null;
        return if (v == .string) try r.a.dupe(u8, v.string) else null;
    }

    fn int(r: *Reader, name: []const u8, key: []const u8) i32 {
        const v = r.get(name, key) orelse return 0;
        return if (v == .integer) std.math.cast(i32, v.integer) orelse 0 else 0;
    }

    fn tileNamed(r: *Reader, name: []const u8) !Tile {
        if (std.mem.eql(u8, name, "|")) return .{ .kind = .gap };
        if (std.mem.eql(u8, name, "~")) return .{ .kind = .spacer };
        if (name.len > 1 and name[0] == '@') return .{ .kind = .provider, .name = try r.a.dupe(u8, name[1..]) };
        var variants: std.ArrayList([]const u8) = .empty;
        if (r.get(name, "variants")) |v| if (v == .array) {
            for (v.array) |x| if (x == .string) try variants.append(r.a, try r.a.dupe(u8, x.string));
        };
        var variant_icons: std.ArrayList(?[]const u8) = .empty;
        for (variants.items) |vn| try variant_icons.append(r.a, try r.str(vn, "icon"));
        return .{
            .name = try r.a.dupe(u8, name),
            .icon = try r.str(name, "icon"),
            .entypo = try r.str(name, "entypo"),
            .arg = r.int(name, "arg"),
            .drop = try r.str(name, "drop"),
            .drop_arg = r.int(name, "drop-arg"),
            .panel = try r.str(name, "panel"),
            .key_action = try r.str(name, "key-action"),
            .key_arg = r.int(name, "key-arg"),
            .tip = try r.str(name, "tip"),
            .state = try r.str(name, "state"),
            .variants = try variants.toOwnedSlice(r.a),
            .variant_icons = try variant_icons.toOwnedSlice(r.a),
        };
    }
};

test "a layout: tracks spliced into views, properties, gaps named by place" {
    const text =
        \\[ribbon]
        \\common = ["|", "b.layers", "@extensions"]
        \\[view]
        \\canvas = ["a.one", "a.two", "+common"]
        \\sketch = ["s.one", "~", "s.end", "+common", "+nothing"]
        \\[tile."a.two"]
        \\icon = "two"
        \\arg = -1
        \\drop = "shape"
        \\variants = ["a.two-x", "a.two-y"]
    ;
    var problems: std.ArrayList([]const u8) = .empty;
    defer {
        for (problems.items) |p| std.testing.allocator.free(p);
        problems.deinit(std.testing.allocator);
    }
    var l = try Layout.parse(std.testing.allocator, text, &problems);
    defer l.deinit();
    const c = l.view("canvas").?;
    try std.testing.expectEqual(@as(usize, 5), c.tiles.len);
    try std.testing.expectEqualStrings("two", c.tiles[1].icon.?);
    try std.testing.expectEqual(@as(i32, -1), c.tiles[1].arg);
    try std.testing.expectEqual(@as(usize, 2), c.tiles[1].variants.len);
    try std.testing.expectEqualStrings("|a.two", c.tiles[2].name);
    try std.testing.expectEqual(Tile.Kind.provider, c.tiles[4].kind);
    const s = l.view("sketch").?;
    try std.testing.expectEqualStrings("~s.one", s.tiles[1].name);
    try std.testing.expectEqualStrings("|s.end", s.tiles[3].name);
    try std.testing.expectEqual(@as(usize, 1), problems.items.len);
}
