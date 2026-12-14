//! Cell styles in an .xlsx file (`xl/styles.xml`), as far as Graven's
//! sheets have them (Mnemopyx, 2026-12-14: what our sheets do, .xlsx
//! carries): fill, text colour, bold, horizontal alignment, number format.
//! Read: each `cellXfs` entry resolved to a `Style` (colours from rgb,
//! the legacy palette or the theme with its tint). Written: one `xf` per
//! style, in order, so a cell's style index is its `s`.

const std = @import("std");
const xml = @import("xml.zig");
const Allocator = std.mem.Allocator;

pub const Align = enum { general, left, centre, right };

pub const Style = struct {
    /// sRGB, 0xRRGGBB.
    fill: ?u24 = null,
    ink: ?u24 = null,
    bold: bool = false,
    alignment: Align = .general,
    /// The number format's code as Excel writes it (`#,##0.00`, `0%`,
    /// `yyyy-mm-dd`); `General` by default.
    format: []const u8 = "General",

    pub fn eql(s: Style, o: Style) bool {
        return s.fill == o.fill and s.ink == o.ink and s.bold == o.bold and s.alignment == o.alignment and std.mem.eql(u8, s.format, o.format);
    }
};

/// The codes of Excel's built-in number formats, by id (en-US).
pub fn builtinFormat(id: u32) ?[]const u8 {
    return switch (id) {
        0 => "General",
        1 => "0",
        2 => "0.00",
        3 => "#,##0",
        4 => "#,##0.00",
        5 => "$#,##0_);($#,##0)",
        6 => "$#,##0_);[Red]($#,##0)",
        7 => "$#,##0.00_);($#,##0.00)",
        8 => "$#,##0.00_);[Red]($#,##0.00)",
        9 => "0%",
        10 => "0.00%",
        11 => "0.00E+00",
        12 => "# ?/?",
        13 => "# ??/??",
        14 => "m/d/yyyy",
        15 => "d-mmm-yy",
        16 => "d-mmm",
        17 => "mmm-yy",
        18 => "h:mm AM/PM",
        19 => "h:mm:ss AM/PM",
        20 => "h:mm",
        21 => "h:mm:ss",
        22 => "m/d/yyyy h:mm",
        37 => "#,##0_);(#,##0)",
        38 => "#,##0_);[Red](#,##0)",
        39 => "#,##0.00_);(#,##0.00)",
        40 => "#,##0.00_);[Red](#,##0.00)",
        44 => "_($* #,##0.00_);_($* (#,##0.00);_($* \"-\"??_);_(@_)",
        45 => "mm:ss",
        46 => "[h]:mm:ss",
        47 => "mmss.0",
        48 => "##0.0E+0",
        49 => "@",
        else => null,
    };
}

/// Excel's legacy palette (`indexed`), 0 to 63.
const palette = [64]u24{
    0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF,
    0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF,
    0x800000, 0x008000, 0x000080, 0x808000, 0x800080, 0x008080, 0xC0C0C0, 0x808080,
    0x9999FF, 0x993366, 0xFFFFCC, 0xCCFFFF, 0x660066, 0xFF8080, 0x0066CC, 0xCCCCFF,
    0x000080, 0xFF00FF, 0xFFFF00, 0x00FFFF, 0x800080, 0x800000, 0x008080, 0x0000FF,
    0x00CCFF, 0xCCFFFF, 0xCCFFCC, 0xFFFF99, 0x99CCFF, 0xFF99CC, 0xCC99FF, 0xFFCC99,
    0x3366FF, 0x33CCCC, 0x99CC00, 0xFFCC00, 0xFF9900, 0xFF6600, 0x666699, 0x969696,
    0x003366, 0x339966, 0x003300, 0x333300, 0x993300, 0x993366, 0x333399, 0x333333,
};

/// The theme's colours in Excel's index order (lt1, dk1, lt2, dk2,
/// accents, links), from `xl/theme/theme1.xml`; Office's defaults where
/// there is none.
pub fn themeColours(theme: []const u8) [12]u24 {
    var out = [12]u24{ 0xFFFFFF, 0x000000, 0xE7E6E6, 0x44546A, 0x4472C4, 0xED7D31, 0xA5A5A5, 0xFFC000, 0x5B9BD5, 0x70AD47, 0x0563C1, 0x954F72 };
    const names = [_][]const u8{ "dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink" };
    // Scheme order dk1, lt1, dk2, lt2 …; Excel's indices swap each pair.
    const slot = [_]usize{ 1, 0, 3, 2, 4, 5, 6, 7, 8, 9, 10, 11 };
    var r: xml.Reader = .init(theme);
    var in_scheme = false;
    var cur: ?usize = null;
    while (r.next()) |t| switch (t) {
        .start => |st| {
            const n = xml.local(st.name);
            if (std.mem.eql(u8, n, "clrScheme")) in_scheme = true;
            if (!in_scheme) continue;
            for (names, 0..) |nm, k| if (std.mem.eql(u8, n, nm)) {
                cur = slot[k];
            };
            if (cur) |k| {
                const v = if (std.mem.eql(u8, n, "srgbClr")) xml.attr(st.attrs, "val") else if (std.mem.eql(u8, n, "sysClr")) xml.attr(st.attrs, "lastClr") else null;
                if (v) |hex| if (std.fmt.parseInt(u24, hex, 16) catch null) |c| {
                    out[k] = c;
                    cur = null;
                };
            }
        },
        .end => |e| if (std.mem.eql(u8, xml.local(e), "clrScheme")) {
            in_scheme = false;
        },
        .text => {},
    };
    return out;
}

/// A `<color …/>`'s sRGB: rgb (ARGB), indexed or theme, tinted; null for
/// `auto` or the system's colours (64, 65).
pub fn colourOf(attrs: []const u8, theme: *const [12]u24) ?u24 {
    if (xml.attr(attrs, "auto")) |v| if (std.mem.eql(u8, v, "1") or std.mem.eql(u8, v, "true")) return null;
    var c: u24 = undefined;
    if (xml.attr(attrs, "rgb")) |v| {
        const hex = if (v.len == 8) v[2..] else v;
        c = std.fmt.parseInt(u24, hex, 16) catch return null;
    } else if (xml.attr(attrs, "indexed")) |v| {
        const k = std.fmt.parseInt(usize, v, 10) catch return null;
        if (k >= palette.len) return null;
        c = palette[k];
    } else if (xml.attr(attrs, "theme")) |v| {
        const k = std.fmt.parseInt(usize, v, 10) catch return null;
        if (k >= theme.len) return null;
        c = theme[k];
    } else return null;
    if (xml.attr(attrs, "tint")) |v| if (std.fmt.parseFloat(f64, v) catch null) |tint| {
        c = tinted(c, tint);
    };
    return c;
}

/// Excel's tint: the colour's HSL lightness moved toward black (below 0)
/// or white (above).
fn tinted(c: u24, tint: f64) u24 {
    const r: f64 = @as(f64, @floatFromInt(c >> 16)) / 255;
    const g: f64 = @as(f64, @floatFromInt((c >> 8) & 0xff)) / 255;
    const b: f64 = @as(f64, @floatFromInt(c & 0xff)) / 255;
    const mx = @max(r, @max(g, b));
    const mn = @min(r, @min(g, b));
    var l = (mx + mn) / 2;
    var h: f64 = 0;
    var s: f64 = 0;
    if (mx != mn) {
        const d = mx - mn;
        s = if (l > 0.5) d / (2 - mx - mn) else d / (mx + mn);
        h = if (mx == r) (g - b) / d + (if (g < b) @as(f64, 6) else 0) else if (mx == g) (b - r) / d + 2 else (r - g) / d + 4;
        h /= 6;
    }
    l = if (tint < 0) l * (1 + tint) else l * (1 - tint) + tint;
    const q = if (l < 0.5) l * (1 + s) else l + s - l * s;
    const p = 2 * l - q;
    const ch = struct {
        fn f(pp: f64, qq: f64, t0: f64) f64 {
            var t = t0;
            if (t < 0) t += 1;
            if (t > 1) t -= 1;
            if (t < 1.0 / 6.0) return pp + (qq - pp) * 6 * t;
            if (t < 0.5) return qq;
            if (t < 2.0 / 3.0) return pp + (qq - pp) * (2.0 / 3.0 - t) * 6;
            return pp;
        }
        fn byte(x: f64) u24 {
            return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
        }
    };
    if (s == 0) {
        const v = ch.byte(l);
        return v << 16 | v << 8 | v;
    }
    return ch.byte(ch.f(p, q, h + 1.0 / 3.0)) << 16 | ch.byte(ch.f(p, q, h)) << 8 | ch.byte(ch.f(p, q, h - 1.0 / 3.0));
}

const Font = struct { bold: bool = false, ink: ?u24 = null };

/// Every `cellXfs` entry of `styles` resolved, in `a`; index 0 the
/// default.
pub fn read(a: Allocator, styles: []const u8, theme: *const [12]u24) Allocator.Error![]const Style {
    var formats: std.AutoHashMapUnmanaged(u32, []const u8) = .empty;
    var fonts: std.ArrayList(Font) = .empty;
    var fills: std.ArrayList(?u24) = .empty;
    var xfs: std.ArrayList(Style) = .empty;
    var r: xml.Reader = .init(styles);
    var section: enum { none, fonts, fills, cell_xfs, other_xfs } = .none;
    var font: ?Font = null;
    var fill: ?struct { solid: bool, colour: ?u24 } = null;
    var xf: ?Style = null;
    while (r.next()) |t| switch (t) {
        .start => |st| {
            const n = xml.local(st.name);
            if (std.mem.eql(u8, n, "numFmt")) {
                const id = std.fmt.parseInt(u32, xml.attr(st.attrs, "numFmtId") orelse "", 10) catch continue;
                try formats.put(a, id, try xml.decode(a, xml.attr(st.attrs, "formatCode") orelse "General"));
            } else if (std.mem.eql(u8, n, "fonts")) {
                section = .fonts;
            } else if (std.mem.eql(u8, n, "fills")) {
                section = .fills;
            } else if (std.mem.eql(u8, n, "cellXfs")) {
                section = .cell_xfs;
            } else if (std.mem.eql(u8, n, "cellStyleXfs") or std.mem.eql(u8, n, "dxfs")) {
                section = .other_xfs;
            } else if (section == .fonts and std.mem.eql(u8, n, "font")) {
                font = .{};
                if (st.empty) {
                    try fonts.append(a, .{});
                    font = null;
                }
            } else if (font != null and std.mem.eql(u8, n, "b")) {
                const v = xml.attr(st.attrs, "val") orelse "1";
                font.?.bold = !(std.mem.eql(u8, v, "0") or std.mem.eql(u8, v, "false"));
            } else if (font != null and std.mem.eql(u8, n, "color")) {
                font.?.ink = colourOf(st.attrs, theme);
            } else if (section == .fills and std.mem.eql(u8, n, "fill")) {
                fill = .{ .solid = false, .colour = null };
                if (st.empty) {
                    try fills.append(a, null);
                    fill = null;
                }
            } else if (fill != null and std.mem.eql(u8, n, "patternFill")) {
                fill.?.solid = std.mem.eql(u8, xml.attr(st.attrs, "patternType") orelse "none", "solid");
            } else if (fill != null and std.mem.eql(u8, n, "fgColor")) {
                fill.?.colour = colourOf(st.attrs, theme);
            } else if (section == .cell_xfs and std.mem.eql(u8, n, "xf")) {
                var s: Style = .{};
                const id = std.fmt.parseInt(u32, xml.attr(st.attrs, "numFmtId") orelse "0", 10) catch 0;
                s.format = formats.get(id) orelse builtinFormat(id) orelse "General";
                const fo = std.fmt.parseInt(usize, xml.attr(st.attrs, "fontId") orelse "0", 10) catch 0;
                if (fo < fonts.items.len) {
                    s.bold = fonts.items[fo].bold;
                    s.ink = fonts.items[fo].ink;
                }
                const fi = std.fmt.parseInt(usize, xml.attr(st.attrs, "fillId") orelse "0", 10) catch 0;
                if (fi < fills.items.len) s.fill = fills.items[fi];
                if (st.empty) {
                    try xfs.append(a, s);
                } else xf = s;
            } else if (xf != null and std.mem.eql(u8, n, "alignment")) {
                const h = xml.attr(st.attrs, "horizontal") orelse "general";
                xf.?.alignment = if (std.mem.eql(u8, h, "left")) .left else if (std.mem.eql(u8, h, "right")) .right else if (std.mem.eql(u8, h, "center") or std.mem.eql(u8, h, "centerContinuous")) .centre else .general;
            }
        },
        .end => |e| {
            const n = xml.local(e);
            if (std.mem.eql(u8, n, "font")) {
                if (font) |f| try fonts.append(a, f);
                font = null;
            } else if (std.mem.eql(u8, n, "fill")) {
                if (fill) |f| try fills.append(a, if (f.solid) f.colour else null);
                fill = null;
            } else if (std.mem.eql(u8, n, "xf")) {
                if (xf) |s| try xfs.append(a, s);
                xf = null;
            } else if (std.mem.eql(u8, n, "fonts") or std.mem.eql(u8, n, "fills") or std.mem.eql(u8, n, "cellXfs") or std.mem.eql(u8, n, "cellStyleXfs") or std.mem.eql(u8, n, "dxfs")) section = .none;
        },
        .text => {},
    };
    if (xfs.items.len == 0) try xfs.append(a, .{});
    return xfs.items;
}

/// `xl/styles.xml` holding `styles` (index 0 should be the default), in
/// `a`.
pub fn write(a: Allocator, styles: []const Style) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a,
        \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        \\<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
    );
    // Number formats of their own (from 164); built-in ones by id.
    var codes: std.ArrayList([]const u8) = .empty;
    defer codes.deinit(a);
    const fmt_ids = try a.alloc(u32, styles.len);
    defer a.free(fmt_ids);
    for (styles, fmt_ids) |s, *id| {
        id.* = for (0..50) |k| {
            if (builtinFormat(@intCast(k))) |b| if (std.mem.eql(u8, b, s.format)) break @intCast(k);
        } else for (codes.items, 0..) |c, k| {
            if (std.mem.eql(u8, c, s.format)) break @intCast(164 + k);
        } else blk: {
            try codes.append(a, s.format);
            break :blk @intCast(164 + codes.items.len - 1);
        };
    }
    if (codes.items.len > 0) {
        try out.print(a, "<numFmts count=\"{d}\">", .{codes.items.len});
        for (codes.items, 0..) |c, k| {
            try out.print(a, "<numFmt numFmtId=\"{d}\" formatCode=\"", .{164 + k});
            try xml.escape(a, &out, c);
            try out.appendSlice(a, "\"/>");
        }
        try out.appendSlice(a, "</numFmts>");
    }
    // A font per (bold, ink); a fill per colour (after Excel's two).
    var fonts: std.ArrayList(Font) = .empty;
    defer fonts.deinit(a);
    try fonts.append(a, .{});
    var fills: std.ArrayList(u24) = .empty;
    defer fills.deinit(a);
    const font_ids = try a.alloc(usize, styles.len);
    defer a.free(font_ids);
    const fill_ids = try a.alloc(usize, styles.len);
    defer a.free(fill_ids);
    for (styles, font_ids, fill_ids) |s, *fo, *fi| {
        const f: Font = .{ .bold = s.bold, .ink = s.ink };
        fo.* = for (fonts.items, 0..) |o, k| {
            if (o.bold == f.bold and o.ink == f.ink) break k;
        } else blk: {
            try fonts.append(a, f);
            break :blk fonts.items.len - 1;
        };
        fi.* = if (s.fill) |c| (for (fills.items, 0..) |o, k| {
            if (o == c) break k + 2;
        } else blk: {
            try fills.append(a, c);
            break :blk fills.items.len + 1;
        }) else 0;
    }
    try out.print(a, "<fonts count=\"{d}\">", .{fonts.items.len});
    for (fonts.items) |f| {
        try out.appendSlice(a, "<font>");
        if (f.bold) try out.appendSlice(a, "<b/>");
        try out.appendSlice(a, "<sz val=\"11\"/>");
        if (f.ink) |c| try out.print(a, "<color rgb=\"FF{X:0>6}\"/>", .{c});
        try out.appendSlice(a, "<name val=\"Calibri\"/><family val=\"2\"/></font>");
    }
    try out.print(a, "</fonts><fills count=\"{d}\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>", .{fills.items.len + 2});
    for (fills.items) |c| try out.print(a, "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF{X:0>6}\"/><bgColor indexed=\"64\"/></patternFill></fill>", .{c});
    try out.appendSlice(a, "</fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>");
    try out.print(a, "<cellXfs count=\"{d}\">", .{styles.len});
    for (styles, fmt_ids, font_ids, fill_ids) |s, fm, fo, fi| {
        try out.print(a, "<xf numFmtId=\"{d}\" fontId=\"{d}\" fillId=\"{d}\" borderId=\"0\" xfId=\"0\"", .{ fm, fo, fi });
        if (fm != 0) try out.appendSlice(a, " applyNumberFormat=\"1\"");
        if (fo != 0) try out.appendSlice(a, " applyFont=\"1\"");
        if (fi != 0) try out.appendSlice(a, " applyFill=\"1\"");
        if (s.alignment != .general) {
            try out.print(a, " applyAlignment=\"1\"><alignment horizontal=\"{s}\"/></xf>", .{switch (s.alignment) {
                .left => "left",
                .centre => "center",
                .right => "right",
                .general => unreachable,
            }});
        } else try out.appendSlice(a, "/>");
    }
    try out.appendSlice(a, "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>");
    return out.toOwnedSlice(a);
}

test "xlsx styles: written and read back; theme tints" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const want = [_]Style{
        .{},
        .{ .bold = true, .fill = 0xFFFF00 },
        .{ .ink = 0xC00000, .alignment = .centre, .format = "#,##0.00" },
        .{ .format = "yyyy-mm-dd", .fill = 0xFFFF00 },
        .{ .format = "0%" },
    };
    const x = try write(a, &want);
    const theme = themeColours("");
    const got = try read(a, x, &theme);
    try std.testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try std.testing.expect(w.eql(g));
    try std.testing.expectEqual(@as(?u24, 0xBFBFBF), colourOf("theme=\"0\" tint=\"-0.249977111117893\"", &theme));
    try std.testing.expectEqual(@as(?u24, 0xFF0000), colourOf("indexed=\"10\"", &theme));
    try std.testing.expectEqual(@as(?u24, null), colourOf("auto=\"1\"", &theme));
}
