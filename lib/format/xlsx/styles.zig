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

/// A cell's border line, as Graven's outlines have them (Excel's others
/// read as the nearest: hair as thin, the dash-dots as dashed).
pub const Line = enum {
    none,
    thin,
    medium,
    thick,
    dashed,
    dotted,
    double,

    pub fn parse(t: []const u8) Line {
        if (std.mem.eql(u8, t, "thin") or std.mem.eql(u8, t, "hair")) return .thin;
        if (std.mem.eql(u8, t, "medium")) return .medium;
        if (std.mem.eql(u8, t, "thick")) return .thick;
        if (std.mem.eql(u8, t, "dotted")) return .dotted;
        if (std.mem.eql(u8, t, "double")) return .double;
        if (std.mem.indexOf(u8, t, "ash") != null or std.mem.indexOf(u8, t, "Dot") != null) return .dashed;
        return .none;
    }
};

/// A cell's four border lines.
pub const Border = struct {
    left: Line = .none,
    right: Line = .none,
    top: Line = .none,
    bottom: Line = .none,

    pub fn eql(b: Border, o: Border) bool {
        return b.left == o.left and b.right == o.right and b.top == o.top and b.bottom == o.bottom;
    }
};

pub const Style = struct {
    /// sRGB, 0xRRGGBB.
    fill: ?u24 = null,
    ink: ?u24 = null,
    bold: bool = false,
    alignment: Align = .general,
    /// The number format's code as Excel writes it (`#,##0.00`, `0%`,
    /// `yyyy-mm-dd`); `General` by default.
    format: []const u8 = "General",
    border: Border = .{},
    /// What Graven's sheets do not have, kept so a file goes out as it
    /// came in (Mnemopyx, 2026-12-14): `kept_keys`' keys, in that order.
    kept: []const Kept = &.{},
    /// In the named cell style "Colour": Graven's Colour format (the
    /// value names the fill; `fill` is that colour, for Excel to show).
    colour: bool = false,

    pub fn eql(s: Style, o: Style) bool {
        return s.colour == o.colour and s.fill == o.fill and s.ink == o.ink and s.bold == o.bold and s.alignment == o.alignment and std.mem.eql(u8, s.format, o.format) and s.border.eql(o.border) and keptEql(s.kept, o.kept);
    }
};

/// A cell attribute Graven does not read: its key (one of `kept_keys`)
/// and its value as text (colours `#RRGGBB`, flags `yes`).
pub const Kept = struct { key: []const u8, value: []const u8 };

/// The attributes kept, in order.
pub const kept_keys = [_][]const u8{
    "font.italic",         "font.underline",       "font.strike",          "font.name",              "font.size",
    "fill.pattern",        "fill.colour",          "align.vertical",       "align.wrap",             "align.indent",
    "align.rotation",      "border.left-colour",   "border.right-colour",  "border.top-colour",      "border.bottom-colour",
    "border.diagonal",     "border.diagonal-colour", "border.diagonal-dir", "protection.locked",     "protection.hidden",
};

fn keptEql(x: []const Kept, y: []const Kept) bool {
    if (x.len != y.len) return false;
    for (x, y) |p, q| if (!std.mem.eql(u8, p.key, q.key) or !std.mem.eql(u8, p.value, q.value)) return false;
    return true;
}

pub fn keptGet(list: []const Kept, key: []const u8) ?[]const u8 {
    for (list) |k| if (std.mem.eql(u8, k.key, key)) return k.value;
    return null;
}

fn keptWith(prefix: []const u8, list: []const Kept, out: *std.ArrayList(Kept), a: Allocator) Allocator.Error!void {
    for (list) |k| if (std.mem.startsWith(u8, k.key, prefix)) try out.append(a, k);
}

/// `list` in `kept_keys`' order.
fn keptSorted(a: Allocator, list: []const Kept) Allocator.Error![]const Kept {
    var out: std.ArrayList(Kept) = .empty;
    for (kept_keys) |key| for (list) |k| if (std.mem.eql(u8, k.key, key)) {
        try out.append(a, k);
        break;
    };
    return out.items;
}

fn hexOf(a: Allocator, c: ?u24) Allocator.Error!?[]const u8 {
    return if (c) |v| try std.fmt.allocPrint(a, "#{X:0>6}", .{v}) else null;
}

fn unhex(t: []const u8) ?u24 {
    const h = if (t.len > 0 and t[0] == '#') t[1..] else t;
    return std.fmt.parseInt(u24, h, 16) catch null;
}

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

const Font = struct { bold: bool = false, ink: ?u24 = null, kept: []const Kept = &.{} };
const Fill = struct { solid: ?u24 = null, kept: []const Kept = &.{} };
const BorderRead = struct { lines: Border = .{}, kept: []const Kept = &.{} };

fn isOn(attrs: []const u8) bool {
    const v = xml.attr(attrs, "val") orelse return true;
    return !(std.mem.eql(u8, v, "0") or std.mem.eql(u8, v, "false"));
}

/// Every `cellXfs` entry of `styles` resolved, in `a`; index 0 the
/// default.
pub fn read(a: Allocator, styles: []const u8, theme: *const [12]u24) Allocator.Error![]const Style {
    var formats: std.AutoHashMapUnmanaged(u32, []const u8) = .empty;
    var fonts: std.ArrayList(Font) = .empty;
    var fills: std.ArrayList(Fill) = .empty;
    var borders: std.ArrayList(BorderRead) = .empty;
    var xfs: std.ArrayList(Style) = .empty;
    var r: xml.Reader = .init(styles);
    var section: enum { none, fonts, fills, borders, cell_xfs, other_xfs } = .none;
    var font: ?Font = null;
    var fill: ?struct { pattern: []const u8 = "none", colour: ?u24 = null } = null;
    var border: ?Border = null;
    var side: ?[]const u8 = null;
    var kept: std.ArrayList(Kept) = .empty;
    var xf: ?Style = null;
    var xf_kept: std.ArrayList(Kept) = .empty;
    // Each cell format's named cell style (`xfId`), and the one named
    // "Colour" (Graven's Colour format), read after them.
    var xf_ids: std.ArrayList(u32) = .empty;
    var colour_xf: ?u32 = null;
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
            } else if (std.mem.eql(u8, n, "borders")) {
                section = .borders;
            } else if (std.mem.eql(u8, n, "cellXfs")) {
                section = .cell_xfs;
            } else if (std.mem.eql(u8, n, "cellStyleXfs") or std.mem.eql(u8, n, "dxfs")) {
                section = .other_xfs;
            } else if (section == .borders and std.mem.eql(u8, n, "border")) {
                border = .{};
                kept = .empty;
                const up = if (xml.attr(st.attrs, "diagonalUp")) |v| std.mem.eql(u8, v, "1") or std.mem.eql(u8, v, "true") else false;
                const down = if (xml.attr(st.attrs, "diagonalDown")) |v| std.mem.eql(u8, v, "1") or std.mem.eql(u8, v, "true") else false;
                if (up or down) try kept.append(a, .{ .key = "border.diagonal-dir", .value = if (up and down) "both" else if (up) "up" else "down" });
                if (st.empty) {
                    try borders.append(a, .{});
                    border = null;
                }
            } else if (border != null and (std.mem.eql(u8, n, "left") or std.mem.eql(u8, n, "right") or std.mem.eql(u8, n, "top") or std.mem.eql(u8, n, "bottom") or std.mem.eql(u8, n, "start") or std.mem.eql(u8, n, "end") or std.mem.eql(u8, n, "diagonal"))) {
                const style = xml.attr(st.attrs, "style") orelse "none";
                const l = Line.parse(style);
                const name: []const u8 = if (std.mem.eql(u8, n, "start")) "left" else if (std.mem.eql(u8, n, "end")) "right" else n;
                if (std.mem.eql(u8, name, "left")) border.?.left = l;
                if (std.mem.eql(u8, name, "right")) border.?.right = l;
                if (std.mem.eql(u8, name, "top")) border.?.top = l;
                if (std.mem.eql(u8, name, "bottom")) border.?.bottom = l;
                if (std.mem.eql(u8, name, "diagonal") and !std.mem.eql(u8, style, "none")) try kept.append(a, .{ .key = "border.diagonal", .value = try a.dupe(u8, style) });
                side = if (st.empty or std.mem.eql(u8, style, "none")) null else name;
            } else if (side != null and std.mem.eql(u8, n, "color")) {
                if (try hexOf(a, colourOf(st.attrs, theme))) |h| try kept.append(a, .{ .key = try std.fmt.allocPrint(a, "border.{s}-colour", .{side.?}), .value = h });
            } else if (section == .fonts and std.mem.eql(u8, n, "font")) {
                font = .{};
                kept = .empty;
                if (st.empty) {
                    try fonts.append(a, .{});
                    font = null;
                }
            } else if (font != null and std.mem.eql(u8, n, "b")) {
                font.?.bold = isOn(st.attrs);
            } else if (font != null and std.mem.eql(u8, n, "i")) {
                if (isOn(st.attrs)) try kept.append(a, .{ .key = "font.italic", .value = "yes" });
            } else if (font != null and std.mem.eql(u8, n, "strike")) {
                if (isOn(st.attrs)) try kept.append(a, .{ .key = "font.strike", .value = "yes" });
            } else if (font != null and std.mem.eql(u8, n, "u")) {
                const v = xml.attr(st.attrs, "val") orelse "single";
                if (!std.mem.eql(u8, v, "none")) try kept.append(a, .{ .key = "font.underline", .value = try a.dupe(u8, v) });
            } else if (font != null and std.mem.eql(u8, n, "sz")) {
                const v = xml.attr(st.attrs, "val") orelse "11";
                if (!std.mem.eql(u8, v, "11")) try kept.append(a, .{ .key = "font.size", .value = try a.dupe(u8, v) });
            } else if (font != null and std.mem.eql(u8, n, "name")) {
                const v = try xml.decode(a, xml.attr(st.attrs, "val") orelse "Calibri");
                if (!std.mem.eql(u8, v, "Calibri")) try kept.append(a, .{ .key = "font.name", .value = v });
            } else if (font != null and std.mem.eql(u8, n, "color")) {
                font.?.ink = colourOf(st.attrs, theme);
            } else if (section == .fills and std.mem.eql(u8, n, "fill")) {
                fill = .{};
                if (st.empty) {
                    try fills.append(a, .{});
                    fill = null;
                }
            } else if (fill != null and std.mem.eql(u8, n, "patternFill")) {
                fill.?.pattern = try a.dupe(u8, xml.attr(st.attrs, "patternType") orelse "none");
            } else if (fill != null and std.mem.eql(u8, n, "fgColor")) {
                fill.?.colour = colourOf(st.attrs, theme);
            } else if (std.mem.eql(u8, n, "cellStyle")) {
                if (std.mem.eql(u8, xml.attr(st.attrs, "name") orelse "", colour_style)) colour_xf = std.fmt.parseInt(u32, xml.attr(st.attrs, "xfId") orelse "", 10) catch null;
            } else if (section == .cell_xfs and std.mem.eql(u8, n, "xf")) {
                try xf_ids.append(a, std.fmt.parseInt(u32, xml.attr(st.attrs, "xfId") orelse "0", 10) catch 0);
                var sx: Style = .{};
                xf_kept = .empty;
                const id = std.fmt.parseInt(u32, xml.attr(st.attrs, "numFmtId") orelse "0", 10) catch 0;
                sx.format = formats.get(id) orelse builtinFormat(id) orelse "General";
                const fo = std.fmt.parseInt(usize, xml.attr(st.attrs, "fontId") orelse "0", 10) catch 0;
                if (fo < fonts.items.len) {
                    sx.bold = fonts.items[fo].bold;
                    sx.ink = fonts.items[fo].ink;
                    try xf_kept.appendSlice(a, fonts.items[fo].kept);
                }
                const fi = std.fmt.parseInt(usize, xml.attr(st.attrs, "fillId") orelse "0", 10) catch 0;
                if (fi < fills.items.len) {
                    sx.fill = fills.items[fi].solid;
                    try xf_kept.appendSlice(a, fills.items[fi].kept);
                }
                const bi = std.fmt.parseInt(usize, xml.attr(st.attrs, "borderId") orelse "0", 10) catch 0;
                if (bi < borders.items.len) {
                    sx.border = borders.items[bi].lines;
                    try xf_kept.appendSlice(a, borders.items[bi].kept);
                }
                if (st.empty) {
                    sx.kept = try keptSorted(a, xf_kept.items);
                    try xfs.append(a, sx);
                } else xf = sx;
            } else if (xf != null and std.mem.eql(u8, n, "alignment")) {
                const h = xml.attr(st.attrs, "horizontal") orelse "general";
                xf.?.alignment = if (std.mem.eql(u8, h, "left")) .left else if (std.mem.eql(u8, h, "right")) .right else if (std.mem.eql(u8, h, "center") or std.mem.eql(u8, h, "centerContinuous")) .centre else .general;
                if (xml.attr(st.attrs, "vertical")) |v| if (!std.mem.eql(u8, v, "bottom")) try xf_kept.append(a, .{ .key = "align.vertical", .value = try a.dupe(u8, v) });
                if (xml.attr(st.attrs, "wrapText")) |v| if (std.mem.eql(u8, v, "1") or std.mem.eql(u8, v, "true")) try xf_kept.append(a, .{ .key = "align.wrap", .value = "yes" });
                if (xml.attr(st.attrs, "indent")) |v| if (!std.mem.eql(u8, v, "0")) try xf_kept.append(a, .{ .key = "align.indent", .value = try a.dupe(u8, v) });
                if (xml.attr(st.attrs, "textRotation")) |v| if (!std.mem.eql(u8, v, "0")) try xf_kept.append(a, .{ .key = "align.rotation", .value = try a.dupe(u8, v) });
            } else if (xf != null and std.mem.eql(u8, n, "protection")) {
                if (xml.attr(st.attrs, "locked")) |v| if (std.mem.eql(u8, v, "0") or std.mem.eql(u8, v, "false")) try xf_kept.append(a, .{ .key = "protection.locked", .value = "no" });
                if (xml.attr(st.attrs, "hidden")) |v| if (std.mem.eql(u8, v, "1") or std.mem.eql(u8, v, "true")) try xf_kept.append(a, .{ .key = "protection.hidden", .value = "yes" });
            }
        },
        .end => |e| {
            const n = xml.local(e);
            if (std.mem.eql(u8, n, "font")) {
                if (font) |f| {
                    var ff = f;
                    ff.kept = kept.items;
                    try fonts.append(a, ff);
                }
                font = null;
            } else if (std.mem.eql(u8, n, "fill")) {
                if (fill) |f| {
                    var out: Fill = .{};
                    if (std.mem.eql(u8, f.pattern, "solid")) {
                        out.solid = f.colour;
                    } else if (!std.mem.eql(u8, f.pattern, "none")) {
                        var k: std.ArrayList(Kept) = .empty;
                        try k.append(a, .{ .key = "fill.pattern", .value = f.pattern });
                        if (try hexOf(a, f.colour)) |h| try k.append(a, .{ .key = "fill.colour", .value = h });
                        out.kept = k.items;
                    }
                    try fills.append(a, out);
                }
                fill = null;
            } else if (std.mem.eql(u8, n, "left") or std.mem.eql(u8, n, "right") or std.mem.eql(u8, n, "top") or std.mem.eql(u8, n, "bottom") or std.mem.eql(u8, n, "start") or std.mem.eql(u8, n, "end") or std.mem.eql(u8, n, "diagonal")) {
                side = null;
            } else if (std.mem.eql(u8, n, "border")) {
                if (border) |b| try borders.append(a, .{ .lines = b, .kept = kept.items });
                border = null;
            } else if (std.mem.eql(u8, n, "xf")) {
                if (xf) |sx| {
                    var x2 = sx;
                    x2.kept = try keptSorted(a, xf_kept.items);
                    try xfs.append(a, x2);
                }
                xf = null;
            } else if (std.mem.eql(u8, n, "borders") or std.mem.eql(u8, n, "fonts") or std.mem.eql(u8, n, "fills") or std.mem.eql(u8, n, "cellXfs") or std.mem.eql(u8, n, "cellStyleXfs") or std.mem.eql(u8, n, "dxfs")) section = .none;
        },
        .text => {},
    };
    if (colour_xf) |cx| if (cx != 0) for (xfs.items, 0..) |*sx, k| {
        if (k < xf_ids.items.len and xf_ids.items[k] == cx) sx.colour = true;
    };
    if (xfs.items.len == 0) try xfs.append(a, .{});
    return xfs.items;
}

/// The named cell style marking Graven's Colour format.
pub const colour_style = "Colour";

/// `xl/styles.xml` holding `styles` (index 0 should be the default), in
/// `a`.
/// `dxfs`: differential styles (conditional formats'), each a `<dxf>`
/// element as written.
pub fn write(a: Allocator, styles: []const Style, dxfs: []const []const u8) Allocator.Error![]u8 {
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
    for (styles, fmt_ids) |sx, *id| {
        id.* = for (0..50) |k| {
            if (builtinFormat(@intCast(k))) |b| if (std.mem.eql(u8, b, sx.format)) break @intCast(k);
        } else for (codes.items, 0..) |c, k| {
            if (std.mem.eql(u8, c, sx.format)) break @intCast(164 + k);
        } else blk: {
            try codes.append(a, sx.format);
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
    // A font, fill and border per distinct one (Excel's own first).
    var arena_state: std.heap.ArenaAllocator = .init(a);
    defer arena_state.deinit();
    const ar = arena_state.allocator();
    var fonts: std.ArrayList(Font) = .empty;
    try fonts.append(ar, .{});
    var fills: std.ArrayList(Fill) = .empty;
    var borders: std.ArrayList(BorderRead) = .empty;
    try borders.append(ar, .{});
    const font_ids = try ar.alloc(usize, styles.len);
    const fill_ids = try ar.alloc(usize, styles.len);
    const border_ids = try ar.alloc(usize, styles.len);
    for (styles, font_ids, fill_ids, border_ids) |sx, *fo, *fi, *bo| {
        var fk: std.ArrayList(Kept) = .empty;
        try keptWith("font.", sx.kept, &fk, ar);
        const f: Font = .{ .bold = sx.bold, .ink = sx.ink, .kept = fk.items };
        fo.* = for (fonts.items, 0..) |o, k| {
            if (o.bold == f.bold and o.ink == f.ink and keptEql(o.kept, f.kept)) break k;
        } else blk: {
            try fonts.append(ar, f);
            break :blk fonts.items.len - 1;
        };
        var lk: std.ArrayList(Kept) = .empty;
        try keptWith("fill.", sx.kept, &lk, ar);
        const fl: Fill = .{ .solid = sx.fill, .kept = if (sx.fill != null) &.{} else lk.items };
        fi.* = if (fl.solid == null and fl.kept.len == 0) 0 else for (fills.items, 0..) |o, k| {
            if (o.solid == fl.solid and keptEql(o.kept, fl.kept)) break k + 2;
        } else blk: {
            try fills.append(ar, fl);
            break :blk fills.items.len + 1;
        };
        var bk: std.ArrayList(Kept) = .empty;
        try keptWith("border.", sx.kept, &bk, ar);
        const br: BorderRead = .{ .lines = sx.border, .kept = bk.items };
        bo.* = for (borders.items, 0..) |o, k| {
            if (o.lines.eql(br.lines) and keptEql(o.kept, br.kept)) break k;
        } else blk: {
            try borders.append(ar, br);
            break :blk borders.items.len - 1;
        };
    }
    try out.print(a, "<fonts count=\"{d}\">", .{fonts.items.len});
    for (fonts.items) |f| {
        try out.appendSlice(a, "<font>");
        if (f.bold) try out.appendSlice(a, "<b/>");
        if (keptGet(f.kept, "font.italic") != null) try out.appendSlice(a, "<i/>");
        if (keptGet(f.kept, "font.strike") != null) try out.appendSlice(a, "<strike/>");
        if (keptGet(f.kept, "font.underline")) |u| {
            try out.appendSlice(a, "<u val=\"");
            try xml.escape(a, &out, u);
            try out.appendSlice(a, "\"/>");
        }
        try out.appendSlice(a, "<sz val=\"");
        try xml.escape(a, &out, keptGet(f.kept, "font.size") orelse "11");
        try out.appendSlice(a, "\"/>");
        if (f.ink) |c| try out.print(a, "<color rgb=\"FF{X:0>6}\"/>", .{c});
        try out.appendSlice(a, "<name val=\"");
        try xml.escape(a, &out, keptGet(f.kept, "font.name") orelse "Calibri");
        try out.appendSlice(a, "\"/><family val=\"2\"/></font>");
    }
    try out.print(a, "</fonts><fills count=\"{d}\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>", .{fills.items.len + 2});
    for (fills.items) |f| {
        if (f.solid) |c| {
            try out.print(a, "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF{X:0>6}\"/><bgColor indexed=\"64\"/></patternFill></fill>", .{c});
            continue;
        }
        try out.appendSlice(a, "<fill><patternFill patternType=\"");
        try xml.escape(a, &out, keptGet(f.kept, "fill.pattern") orelse "none");
        try out.appendSlice(a, "\">");
        if (keptGet(f.kept, "fill.colour")) |c| if (unhex(c)) |v| try out.print(a, "<fgColor rgb=\"FF{X:0>6}\"/>", .{v});
        try out.appendSlice(a, "<bgColor indexed=\"64\"/></patternFill></fill>");
    }
    try out.print(a, "</fills><borders count=\"{d}\">", .{borders.items.len});
    for (borders.items) |b| {
        const dir = keptGet(b.kept, "border.diagonal-dir") orelse "";
        try out.appendSlice(a, "<border");
        if (std.mem.eql(u8, dir, "up") or std.mem.eql(u8, dir, "both")) try out.appendSlice(a, " diagonalUp=\"1\"");
        if (std.mem.eql(u8, dir, "down") or std.mem.eql(u8, dir, "both")) try out.appendSlice(a, " diagonalDown=\"1\"");
        try out.append(a, '>');
        inline for (.{ "left", "right", "top", "bottom" }) |sd| {
            const l = @field(b.lines, sd);
            if (l == .none) {
                try out.appendSlice(a, "<" ++ sd ++ "/>");
            } else {
                const c = if (keptGet(b.kept, "border." ++ sd ++ "-colour")) |h| unhex(h) else null;
                if (c) |v| {
                    try out.print(a, "<" ++ sd ++ " style=\"{s}\"><color rgb=\"FF{X:0>6}\"/></" ++ sd ++ ">", .{ @tagName(l), v });
                } else try out.print(a, "<" ++ sd ++ " style=\"{s}\"><color indexed=\"64\"/></" ++ sd ++ ">", .{@tagName(l)});
            }
        }
        if (keptGet(b.kept, "border.diagonal")) |ds| {
            try out.appendSlice(a, "<diagonal style=\"");
            try xml.escape(a, &out, ds);
            try out.appendSlice(a, "\">");
            if (keptGet(b.kept, "border.diagonal-colour")) |h| if (unhex(h)) |v| try out.print(a, "<color rgb=\"FF{X:0>6}\"/>", .{v});
            try out.appendSlice(a, "</diagonal></border>");
        } else try out.appendSlice(a, "<diagonal/></border>");
    }
    const any_colour = for (styles) |sx| {
        if (sx.colour) break true;
    } else false;
    try out.appendSlice(a, "</borders>");
    try out.appendSlice(a, if (any_colour) "<cellStyleXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>" else "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>");
    try out.print(a, "<cellXfs count=\"{d}\">", .{styles.len});
    for (styles, fmt_ids, font_ids, fill_ids, border_ids) |sx, fm, fo, fi, bo| {
        try out.print(a, "<xf numFmtId=\"{d}\" fontId=\"{d}\" fillId=\"{d}\" borderId=\"{d}\" xfId=\"{d}\"", .{ fm, fo, fi, bo, @intFromBool(sx.colour) });
        if (fm != 0) try out.appendSlice(a, " applyNumberFormat=\"1\"");
        if (fo != 0) try out.appendSlice(a, " applyFont=\"1\"");
        if (fi != 0) try out.appendSlice(a, " applyFill=\"1\"");
        if (bo != 0) try out.appendSlice(a, " applyBorder=\"1\"");
        const valign = keptGet(sx.kept, "align.vertical");
        const wrap = keptGet(sx.kept, "align.wrap") != null;
        const indent = keptGet(sx.kept, "align.indent");
        const rot = keptGet(sx.kept, "align.rotation");
        const unlocked = keptGet(sx.kept, "protection.locked") != null;
        const hidden = keptGet(sx.kept, "protection.hidden") != null;
        const aligned = sx.alignment != .general or valign != null or wrap or indent != null or rot != null;
        if (aligned) try out.appendSlice(a, " applyAlignment=\"1\"");
        if (unlocked or hidden) try out.appendSlice(a, " applyProtection=\"1\"");
        if (!aligned and !unlocked and !hidden) {
            try out.appendSlice(a, "/>");
            continue;
        }
        try out.append(a, '>');
        if (aligned) {
            try out.appendSlice(a, "<alignment");
            if (sx.alignment != .general) try out.print(a, " horizontal=\"{s}\"", .{switch (sx.alignment) {
                .left => "left",
                .centre => "center",
                .right => "right",
                .general => unreachable,
            }});
            inline for (.{ .{ "vertical", valign }, .{ "indent", indent }, .{ "textRotation", rot } }) |kv| if (kv[1]) |v| {
                try out.appendSlice(a, " " ++ kv[0] ++ "=\"");
                try xml.escape(a, &out, v);
                try out.append(a, '"');
            };
            if (wrap) try out.appendSlice(a, " wrapText=\"1\"");
            try out.appendSlice(a, "/>");
        }
        if (unlocked or hidden) try out.print(a, "<protection locked=\"{s}\" hidden=\"{s}\"/>", .{ if (unlocked) "0" else "1", if (hidden) "1" else "0" });
        try out.appendSlice(a, "</xf>");
    }
    try out.appendSlice(a, if (any_colour) "</cellXfs><cellStyles count=\"2\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/><cellStyle name=\"" ++ colour_style ++ "\" xfId=\"1\"/></cellStyles>" else "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>");
    if (dxfs.len > 0) {
        try out.print(a, "<dxfs count=\"{d}\">", .{dxfs.len});
        for (dxfs) |d| try out.appendSlice(a, d);
        try out.appendSlice(a, "</dxfs>");
    }
    try out.appendSlice(a, "</styleSheet>");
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
        .{ .border = .{ .top = .thin, .bottom = .double, .left = .dashed } },
        .{ .border = .{ .right = .thick }, .bold = true },
        .{ .kept = &.{ .{ .key = "font.italic", .value = "yes" }, .{ .key = "font.name", .value = "Arial" }, .{ .key = "font.size", .value = "14" }, .{ .key = "fill.pattern", .value = "lightUp" }, .{ .key = "fill.colour", .value = "#0070C0" }, .{ .key = "align.vertical", .value = "top" }, .{ .key = "align.wrap", .value = "yes" }, .{ .key = "protection.locked", .value = "no" } } },
        .{ .border = .{ .left = .thin }, .kept = &.{ .{ .key = "border.left-colour", .value = "#FF0000" }, .{ .key = "border.diagonal", .value = "thin" }, .{ .key = "border.diagonal-dir", .value = "down" } } },
        // Graven's Colour format: the named cell style "Colour".
        .{ .colour = true, .fill = 0xFF6347 },
        .{ .colour = true, .fill = 0x40E0D0, .format = ";;;" },
    };
    const x = try write(a, &want, &.{});
    const theme = themeColours("");
    const got = try read(a, x, &theme);
    try std.testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try std.testing.expect(w.eql(g));
    try std.testing.expectEqual(@as(?u24, 0xBFBFBF), colourOf("theme=\"0\" tint=\"-0.249977111117893\"", &theme));
    try std.testing.expectEqual(@as(?u24, 0xFF0000), colourOf("indexed=\"10\"", &theme));
    try std.testing.expectEqual(@as(?u24, null), colourOf("auto=\"1\"", &theme));
}

test "xlsx styles: self-closing border sides (openpyxl's)" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const x =
        \\<styleSheet><fonts count="1"><font><sz val="11"/></font></fonts><fills count="1"><fill><patternFill/></fill></fills><borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><bottom style="medium"/></border></borders><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0"/></cellXfs></styleSheet>
    ;
    const theme = themeColours("");
    const got = try read(arena.allocator(), x, &theme);
    try std.testing.expectEqual(Line.medium, got[1].border.bottom);
}
