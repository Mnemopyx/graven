//! Raster image files: which format bytes are in, and what they say of
//! themselves, read from their headers and metadata without decoding a
//! pixel (Mnemopyx, 2026-12-16: the image inspector shows properties
//! common to every image and those each format embeds). The formats are
//! those the GUI's decoder (DVUI's stb_image) reads. (lib/format,
//! docs/source-layout.md.)

const std = @import("std");
const core = @import("graven_core");
const Allocator = std.mem.Allocator;

pub const info: core.FormatInfo = .{
    .id = "image",
    .name = "Raster image",
    .description = "PNG, JPEG, BMP, GIF, TGA, PSD, PNM and PIC images, placed as references or painting image fills; their properties read from their headers.",
    .extensions = &.{ ".png", ".jpg", ".jpeg", ".bmp", ".gif", ".tga", ".psd", ".pnm", ".ppm", ".pgm", ".pic" },
    .media_type = "image/*",
    .reads = true,
    .writes = false,
};

/// The raster formats Graven reads, saved by name.
pub const Format = enum {
    png,
    jpeg,
    bmp,
    gif,
    tga,
    psd,
    pnm,
    pic,

    /// Them all, for a message.
    pub const names = "PNG, JPEG, BMP, GIF, TGA, PSD, PNM or PIC";
    /// File name patterns, for a file dialog.
    pub const patterns = [_][]const u8{ "*.png", "*.jpg", "*.jpeg", "*.bmp", "*.gif", "*.tga", "*.psd", "*.pnm", "*.ppm", "*.pgm", "*.pic" };

    /// The format `bytes` are in, by their signature; null for none known
    /// (TGA has none: a file the decoder reads that matches none is one).
    pub fn sniff(bytes: []const u8) ?Format {
        const has = std.mem.startsWith;
        if (has(u8, bytes, "\x89PNG\r\n\x1a\n")) return .png;
        if (has(u8, bytes, "\xff\xd8\xff")) return .jpeg;
        if (has(u8, bytes, "BM")) return .bmp;
        if (has(u8, bytes, "GIF87a") or has(u8, bytes, "GIF89a")) return .gif;
        if (has(u8, bytes, "8BPS")) return .psd;
        if (has(u8, bytes, "\x53\x80\xf6\x34")) return .pic;
        if (bytes.len >= 2 and bytes[0] == 'P' and bytes[1] >= '1' and bytes[1] <= '7') return .pnm;
        return null;
    }

    /// How people name it.
    pub fn label(f: Format) []const u8 {
        return switch (f) {
            .png => "PNG",
            .jpeg => "JPEG",
            .bmp => "BMP",
            .gif => "GIF",
            .tga => "TGA (Truevision)",
            .psd => "PSD (Photoshop)",
            .pnm => "PNM (Netpbm)",
            .pic => "PIC (Softimage)",
        };
    }
};

/// One property: its name and its value as text.
pub const Prop = struct { key: []const u8, value: []const u8 };

/// What an image file says of itself.
pub const Properties = struct {
    /// Every format has these, where the file gives them: format, pixel
    /// size, bit depth, colour, resolution, colour profile, frames, size.
    common: []const Prop,
    /// What this format embeds besides: text, camera data, comments …
    embedded: []const Prop,
};

/// The properties of image file `bytes` (in `format`), in `a`. A file cut
/// short gives what was read before the cut.
pub fn properties(a: Allocator, bytes: []const u8, format: Format) Allocator.Error!Properties {
    var r: Reader = .{ .a = a, .b = bytes };
    try r.common("Format", "{s}", .{format.label()});
    const parsed = switch (format) {
        .png => png(&r),
        .jpeg => jpeg(&r),
        .bmp => bmp(&r),
        .gif => gif(&r),
        .tga => tga(&r),
        .psd => psd(&r),
        .pnm => pnm(&r),
        .pic => pic(&r),
    };
    parsed catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Short => {},
    };
    try r.common("File size", "{d} bytes", .{bytes.len});
    // In one order whatever the file's: as `order` lists them.
    std.mem.sortUnstable(Prop, r.c.items, {}, struct {
        fn lt(_: void, x: Prop, y: Prop) bool {
            return rank(x.key) < rank(y.key);
        }
    }.lt);
    return .{ .common = r.c.items, .embedded = r.e.items };
}

const Error = error{ OutOfMemory, Short };

/// The common properties, in the order shown.
pub const order = [_][]const u8{ "Format", "Pixels", "Bit depth", "Colour", "Resolution in file", "Colour profile", "Frames", "File size" };

fn rank(key: []const u8) usize {
    for (order, 0..) |k, i| if (std.mem.eql(u8, k, key)) return i;
    return order.len;
}

const Reader = struct {
    a: Allocator,
    b: []const u8,
    c: std.ArrayList(Prop) = .empty,
    e: std.ArrayList(Prop) = .empty,

    fn common(r: *Reader, key: []const u8, comptime fmt: []const u8, args: anytype) Allocator.Error!void {
        try r.c.append(r.a, .{ .key = key, .value = try std.fmt.allocPrint(r.a, fmt, args) });
    }
    fn embed(r: *Reader, key: []const u8, comptime fmt: []const u8, args: anytype) Allocator.Error!void {
        try r.e.append(r.a, .{ .key = try r.a.dupe(u8, key), .value = try std.fmt.allocPrint(r.a, fmt, args) });
    }
    fn size(r: *Reader, w: u64, h: u64) Allocator.Error!void {
        try r.common("Pixels", "{d} × {d}", .{ w, h });
    }
    fn dpi(r: *Reader, x: f64, y: f64) Allocator.Error!void {
        if (!(x > 0)) return;
        if (@abs(x - y) < 0.01) try r.common("Resolution in file", "{d:.0} dpi", .{x}) else try r.common("Resolution in file", "{d:.0} × {d:.0} dpi", .{ x, y });
    }
};

fn slice(b: []const u8, at: usize, n: usize) Error![]const u8 {
    if (at > b.len or n > b.len - at) return error.Short;
    return b[at .. at + n];
}
fn be(comptime T: type, b: []const u8, at: usize) Error!T {
    return std.mem.readInt(T, (try slice(b, at, @sizeOf(T)))[0..@sizeOf(T)], .big);
}
fn le(comptime T: type, b: []const u8, at: usize) Error!T {
    return std.mem.readInt(T, (try slice(b, at, @sizeOf(T)))[0..@sizeOf(T)], .little);
}

/// Text cut at its first NUL, trimmed, made printable (Latin-1 bytes that
/// are not UTF-8 become '?').
fn text(a: Allocator, raw: []const u8) Allocator.Error![]const u8 {
    const end = std.mem.indexOfScalar(u8, raw, 0) orelse raw.len;
    const t = std.mem.trim(u8, raw[0..end], " \t\r\n");
    if (std.unicode.utf8ValidateSlice(t)) return a.dupe(u8, t);
    const out = try a.dupe(u8, t);
    for (out) |*ch| if (ch.* >= 0x80) {
        ch.* = '?';
    };
    return out;
}

// PNG ------------------------------------------------------------------------

fn png(r: *Reader) Error!void {
    const b = r.b;
    var at: usize = 8;
    var frames: ?u32 = null;
    while (at + 8 <= b.len) {
        const len = try be(u32, b, at);
        const kind = b[at + 4 .. at + 8];
        const d = try slice(b, at + 8, len);
        at += 12 + @as(usize, len);
        if (std.mem.eql(u8, kind, "IHDR") and d.len >= 13) {
            try r.size(try be(u32, d, 0), try be(u32, d, 4));
            try r.common("Bit depth", "{d} per channel", .{d[8]});
            try r.common("Colour", "{s}", .{switch (d[9]) {
                0 => "greyscale",
                2 => "RGB",
                3 => "indexed (palette)",
                4 => "greyscale with alpha",
                6 => "RGBA",
                else => "unknown",
            }});
            try r.embed("Interlaced", "{s}", .{if (d[12] == 1) "yes (Adam7)" else "no"});
        } else if (std.mem.eql(u8, kind, "pHYs") and d.len >= 9) {
            if (d[8] == 1) try r.dpi(@as(f64, @floatFromInt(try be(u32, d, 0))) * 0.0254, @as(f64, @floatFromInt(try be(u32, d, 4))) * 0.0254) else try r.embed("Pixel aspect", "{d} : {d}", .{ try be(u32, d, 0), try be(u32, d, 4) });
        } else if (std.mem.eql(u8, kind, "iCCP")) {
            try r.common("Colour profile", "{s} (embedded)", .{try text(r.a, d)});
        } else if (std.mem.eql(u8, kind, "sRGB") and d.len >= 1) {
            try r.common("Colour profile", "sRGB ({s})", .{switch (d[0]) {
                0 => "perceptual",
                1 => "relative colorimetric",
                2 => "saturation",
                else => "absolute colorimetric",
            }});
        } else if (std.mem.eql(u8, kind, "gAMA") and d.len >= 4) {
            try r.embed("Gamma", "{d:.5}", .{@as(f64, @floatFromInt(try be(u32, d, 0))) / 100000.0});
        } else if (std.mem.eql(u8, kind, "cHRM")) {
            try r.embed("Chromaticities", "{s}", .{"given"});
        } else if (std.mem.eql(u8, kind, "tIME") and d.len >= 7) {
            try r.embed("Last changed", "{d}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} UTC", .{ try be(u16, d, 0), d[2], d[3], d[4], d[5], d[6] });
        } else if (std.mem.eql(u8, kind, "tEXt")) {
            const k = std.mem.indexOfScalar(u8, d, 0) orelse continue;
            try r.embed(try text(r.a, d[0..k]), "{s}", .{try text(r.a, d[k + 1 ..])});
        } else if (std.mem.eql(u8, kind, "zTXt")) {
            const k = std.mem.indexOfScalar(u8, d, 0) orelse continue;
            try r.embed(try text(r.a, d[0..k]), "(compressed text, {d} bytes)", .{d.len - k - 2});
        } else if (std.mem.eql(u8, kind, "iTXt")) {
            // keyword \0 compressed method lang \0 translated \0 text
            const k = std.mem.indexOfScalar(u8, d, 0) orelse continue;
            if (k + 3 > d.len) continue;
            const compressed = d[k + 1] != 0;
            var p = k + 3;
            const lang_end = std.mem.indexOfScalarPos(u8, d, p, 0) orelse continue;
            p = lang_end + 1;
            const tr_end = std.mem.indexOfScalarPos(u8, d, p, 0) orelse continue;
            p = tr_end + 1;
            if (compressed) try r.embed(try text(r.a, d[0..k]), "(compressed text, {d} bytes)", .{d.len - p}) else try r.embed(try text(r.a, d[0..k]), "{s}", .{try text(r.a, d[p..])});
        } else if (std.mem.eql(u8, kind, "eXIf")) {
            try exif(r, d);
        } else if (std.mem.eql(u8, kind, "acTL") and d.len >= 8) {
            frames = try be(u32, d, 0);
            const loops = try be(u32, d, 4);
            if (loops == 0) try r.embed("Loops", "{s}", .{"forever"}) else try r.embed("Loops", "{d}", .{loops});
        } else if (std.mem.eql(u8, kind, "IEND")) break;
    }
    if (frames) |n| try r.common("Frames", "{d} (animated PNG; the first is shown)", .{n});
}

// JPEG -----------------------------------------------------------------------

fn jpeg(r: *Reader) Error!void {
    const b = r.b;
    var at: usize = 2;
    var icc_bytes: usize = 0;
    while (at + 4 <= b.len) {
        if (b[at] != 0xff) break;
        const m = b[at + 1];
        if (m == 0xd8 or (m >= 0xd0 and m <= 0xd7) or m == 0x01 or m == 0xff) {
            at += if (m == 0xff) 1 else 2;
            continue;
        }
        if (m == 0xd9 or m == 0xda) break; // end, start of scan
        const len = try be(u16, b, at + 2);
        if (len < 2) break;
        const d = try slice(b, at + 4, len - 2);
        at += 2 + @as(usize, len);
        switch (m) {
            0xc0...0xc3, 0xc5...0xc7, 0xc9...0xcb, 0xcd...0xcf => if (d.len >= 6) {
                try r.size(try be(u16, d, 3), try be(u16, d, 1));
                try r.common("Bit depth", "{d} per channel", .{d[0]});
                try r.common("Colour", "{s}", .{switch (d[5]) {
                    1 => "greyscale",
                    3 => "YCbCr (RGB)",
                    4 => "CMYK",
                    else => "unknown",
                }});
                try r.embed("Coding", "{s}", .{switch (m) {
                    0xc0 => "baseline",
                    0xc1 => "extended sequential",
                    0xc2 => "progressive",
                    0xc3 => "lossless",
                    else => "arithmetic or hierarchical",
                }});
            },
            0xe0 => if (std.mem.startsWith(u8, d, "JFIF\x00") and d.len >= 12) {
                try r.embed("JFIF", "{d}.{d:0>2}", .{ d[5], d[6] });
                const x: f64 = @floatFromInt(try be(u16, d, 8));
                const y: f64 = @floatFromInt(try be(u16, d, 10));
                switch (d[7]) {
                    1 => try r.dpi(x, y),
                    2 => try r.dpi(x * 2.54, y * 2.54),
                    else => try r.embed("Pixel aspect", "{d} : {d}", .{ x, y }),
                }
            },
            0xe1 => if (std.mem.startsWith(u8, d, "Exif\x00\x00")) {
                try exif(r, d[6..]);
            } else if (std.mem.startsWith(u8, d, "http://ns.adobe.com/xap/1.0/\x00")) {
                try r.embed("XMP", "{d} bytes", .{d.len - 29});
            },
            0xe2 => if (std.mem.startsWith(u8, d, "ICC_PROFILE\x00")) {
                icc_bytes += d.len -| 14;
            },
            0xee => if (std.mem.startsWith(u8, d, "Adobe")) try r.embed("Adobe", "{s}", .{"APP14 marker"}),
            0xfe => try r.embed("Comment", "{s}", .{try text(r.a, d)}),
            else => {},
        }
    }
    if (icc_bytes > 0) try r.common("Colour profile", "embedded ICC, {d} bytes", .{icc_bytes});
}

// EXIF (TIFF structure, in JPEG APP1 and PNG eXIf) ---------------------------

fn exif(r: *Reader, d: []const u8) Error!void {
    if (d.len < 8) return;
    const little = d[0] == 'I';
    const rd = struct {
        fn u16_(x: []const u8, at: usize, l: bool) Error!u16 {
            return if (l) le(u16, x, at) else be(u16, x, at);
        }
        fn u32_(x: []const u8, at: usize, l: bool) Error!u32 {
            return if (l) le(u32, x, at) else be(u32, x, at);
        }
    };
    const ifd0 = try rd.u32_(d, 4, little);
    var res: [2]f64 = .{ 0, 0 };
    var unit: u16 = 2;
    var sub: ?u32 = null;
    var pass: u8 = 0;
    var ifd: u32 = ifd0;
    while (pass < 2) : (pass += 1) {
        const n = rd.u16_(d, ifd, little) catch return;
        for (0..n) |i| {
            const e = ifd + 2 + @as(u32, @intCast(i)) * 12;
            const tag = try rd.u16_(d, e, little);
            const typ = try rd.u16_(d, e + 2, little);
            const count = try rd.u32_(d, e + 4, little);
            const val_at: u32 = if (typeSize(typ) * count <= 4) e + 8 else try rd.u32_(d, e + 8, little);
            const name: ?[]const u8 = switch (tag) {
                0x010e => "Description",
                0x010f => "Camera make",
                0x0110 => "Camera model",
                0x0131 => "Software",
                0x0132 => "Date",
                0x013b => "Artist",
                0x8298 => "Copyright",
                0x9003 => "Date taken",
                0xa434 => "Lens",
                else => null,
            };
            if (name) |k| if (typ == 2) {
                try r.embed(k, "{s}", .{try text(r.a, try slice(d, val_at, count))});
                continue;
            };
            switch (tag) {
                0x0112 => try r.embed("Orientation", "{s}", .{switch (try rd.u16_(d, val_at, little)) {
                    1 => "upright",
                    2 => "mirrored",
                    3 => "turned 180°",
                    4 => "mirrored, turned 180°",
                    5 => "mirrored, turned 90° anticlockwise",
                    6 => "turned 90° clockwise",
                    7 => "mirrored, turned 90° clockwise",
                    8 => "turned 90° anticlockwise",
                    else => "unknown",
                }}),
                0x011a, 0x011b => res[tag - 0x011a] = rational(d, val_at, little) catch 0,
                0x0128 => unit = try rd.u16_(d, val_at, little),
                0x8769 => sub = try rd.u32_(d, val_at, little),
                0x829a => {
                    const t = rational(d, val_at, little) catch continue;
                    if (t > 0 and t < 1) try r.embed("Exposure", "1/{d:.0} s", .{1 / t}) else try r.embed("Exposure", "{d} s", .{t});
                },
                0x829d => try r.embed("Aperture", "f/{d:.1}", .{rational(d, val_at, little) catch continue}),
                0x8827 => try r.embed("ISO", "{d}", .{try rd.u16_(d, val_at, little)}),
                0x920a => try r.embed("Focal length", "{d:.1} mm", .{rational(d, val_at, little) catch continue}),
                else => {},
            }
        }
        ifd = sub orelse break;
        sub = null;
    }
    if (res[0] > 0) switch (unit) {
        2 => try r.embed("EXIF resolution", "{d:.0} dpi", .{res[0]}),
        3 => try r.embed("EXIF resolution", "{d:.0} dpi", .{res[0] * 2.54}),
        else => {},
    };
}

fn typeSize(t: u16) u32 {
    return switch (t) {
        1, 2, 6, 7 => 1,
        3, 8 => 2,
        4, 9, 11 => 4,
        5, 10, 12 => 8,
        else => 1,
    };
}

fn rational(d: []const u8, at: u32, little: bool) Error!f64 {
    const n: f64 = @floatFromInt(if (little) try le(u32, d, at) else try be(u32, d, at));
    const m: f64 = @floatFromInt(if (little) try le(u32, d, at + 4) else try be(u32, d, at + 4));
    return if (m == 0) error.Short else n / m;
}

// BMP ------------------------------------------------------------------------

fn bmp(r: *Reader) Error!void {
    const b = r.b;
    const hs = try le(u32, b, 14);
    if (hs == 12) {
        try r.size(try le(u16, b, 18), try le(u16, b, 20));
        try r.common("Bit depth", "{d} per pixel", .{try le(u16, b, 24)});
        try r.embed("Header", "{s}", .{"OS/2 1.x (BITMAPCOREHEADER)"});
        return;
    }
    const w = try le(i32, b, 18);
    const h = try le(i32, b, 22);
    try r.size(@abs(w), @abs(h));
    const bpp = try le(u16, b, 28);
    try r.common("Bit depth", "{d} per pixel", .{bpp});
    try r.common("Colour", "{s}", .{if (bpp <= 8) "indexed (palette)" else if (bpp == 32) "RGB(A)" else "RGB"});
    const ppm_x: f64 = @floatFromInt(try le(i32, b, 38));
    const ppm_y: f64 = @floatFromInt(try le(i32, b, 42));
    try r.dpi(ppm_x * 0.0254, ppm_y * 0.0254);
    try r.embed("Header", "{s}", .{switch (hs) {
        40 => "Windows 3 (BITMAPINFOHEADER)",
        52, 56 => "Adobe (BITMAPV2/V3INFOHEADER)",
        64 => "OS/2 2.x",
        108 => "Windows 95 (BITMAPV4HEADER)",
        124 => "Windows 98 (BITMAPV5HEADER)",
        else => "unknown",
    }});
    try r.embed("Compression", "{s}", .{switch (try le(u32, b, 30)) {
        0 => "none",
        1 => "RLE 8-bit",
        2 => "RLE 4-bit",
        3 => "bit fields",
        4 => "JPEG",
        5 => "PNG",
        6 => "alpha bit fields",
        else => "unknown",
    }});
    try r.embed("Rows", "{s}", .{if (h < 0) "top down" else "bottom up"});
    const used = try le(u32, b, 46);
    if (used > 0) try r.embed("Palette colours", "{d}", .{used});
    if (hs >= 108) {
        const cs = try slice(b, 14 + 56, 4);
        if (std.mem.eql(u8, cs, "sRGB") or std.mem.eql(u8, cs, "BGRs")) try r.common("Colour profile", "{s}", .{"sRGB"}) else if (std.mem.eql(u8, cs, "MBED") or std.mem.eql(u8, cs, "DEBM")) try r.common("Colour profile", "embedded ICC, {d} bytes", .{le(u32, b, 14 + 116) catch 0}) else if (std.mem.eql(u8, cs, "LINK") or std.mem.eql(u8, cs, "KNIL")) try r.common("Colour profile", "{s}", .{"linked file"});
    }
}

// GIF ------------------------------------------------------------------------

fn gif(r: *Reader) Error!void {
    const b = r.b;
    try r.embed("Version", "{s}", .{try slice(b, 0, 6)});
    try r.size(try le(u16, b, 6), try le(u16, b, 8));
    const flags = (try slice(b, 10, 1))[0];
    const global = flags & 0x80 != 0;
    try r.common("Bit depth", "{d} per channel", .{((flags >> 4) & 7) + 1});
    try r.common("Colour", "{s}", .{"indexed (palette)"});
    var at: usize = 13;
    if (global) {
        const n = @as(usize, 1) << @intCast((flags & 7) + 1);
        try r.embed("Palette colours", "{d}", .{n});
        at += 3 * n;
    }
    var frames: u32 = 0;
    var delay: u32 = 0;
    while (at < b.len) {
        switch (b[at]) {
            0x2c => {
                frames += 1;
                const f = (try slice(b, at + 9, 1))[0];
                at += 10;
                if (f & 0x80 != 0) at += 3 * (@as(usize, 1) << @intCast((f & 7) + 1));
                at += 1; // LZW minimum code size
                at = try skipBlocks(b, at);
            },
            0x21 => {
                const label = (try slice(b, at + 1, 1))[0];
                const first = at + 2;
                const end = try skipBlocks(b, first);
                switch (label) {
                    0xf9 => delay += le(u16, b, first + 2) catch 0,
                    0xfe => try r.embed("Comment", "{s}", .{try text(r.a, try joinBlocks(r.a, b, first))}),
                    0xff => {
                        const app = try slice(b, first + 1, 11);
                        if (std.mem.eql(u8, app, "NETSCAPE2.0") or std.mem.eql(u8, app, "ANIMEXTS1.0")) {
                            const loops = le(u16, b, first + 14) catch 0;
                            if (loops == 0) try r.embed("Loops", "{s}", .{"forever"}) else try r.embed("Loops", "{d}", .{loops});
                        } else if (std.mem.eql(u8, app, "XMP DataXMP")) try r.embed("XMP", "{s}", .{"present"}) else try r.embed("Application data", "{s}", .{try text(r.a, app)});
                    },
                    else => {},
                }
                at = end;
            },
            else => break, // 0x3b: the end
        }
    }
    if (frames > 1) {
        try r.common("Frames", "{d} (animated; the first is shown)", .{frames});
        try r.embed("Duration", "{d:.2} s", .{@as(f64, @floatFromInt(delay)) / 100});
    } else try r.common("Frames", "{d}", .{frames});
}

fn skipBlocks(b: []const u8, start: usize) Error!usize {
    var at = start;
    while (true) {
        const n = (try slice(b, at, 1))[0];
        at += 1 + @as(usize, n);
        if (n == 0) return at;
    }
}

fn joinBlocks(a: Allocator, b: []const u8, start: usize) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var at = start;
    while (true) {
        const n = (try slice(b, at, 1))[0];
        if (n == 0) return out.items;
        try out.appendSlice(a, try slice(b, at + 1, n));
        at += 1 + @as(usize, n);
    }
}

// TGA ------------------------------------------------------------------------

fn tga(r: *Reader) Error!void {
    const b = r.b;
    const id_len = (try slice(b, 0, 1))[0];
    const kind = (try slice(b, 2, 1))[0];
    try r.size(try le(u16, b, 12), try le(u16, b, 14));
    const bpp = (try slice(b, 16, 1))[0];
    const desc = (try slice(b, 17, 1))[0];
    try r.common("Bit depth", "{d} per pixel", .{bpp});
    try r.common("Colour", "{s}", .{switch (kind & 7) {
        1 => "indexed (palette)",
        2 => if (desc & 15 > 0) "RGBA" else "RGB",
        3 => "greyscale",
        else => "unknown",
    }});
    try r.embed("Compression", "{s}", .{if (kind & 8 != 0) "run-length" else "none"});
    try r.embed("Origin", "{s}", .{if (desc & 0x20 != 0) "top left" else "bottom left"});
    if (desc & 15 > 0) try r.embed("Alpha bits", "{d}", .{desc & 15});
    if (id_len > 0) try r.embed("Image ID", "{s}", .{try text(r.a, try slice(b, 18, id_len))});
}

// PSD ------------------------------------------------------------------------

fn psd(r: *Reader) Error!void {
    const b = r.b;
    const version = try be(u16, b, 4);
    try r.embed("Version", "{s}", .{if (version == 2) "PSB (large document)" else "PSD"});
    const channels = try be(u16, b, 12);
    try r.size(try be(u32, b, 18), try be(u32, b, 14));
    try r.common("Bit depth", "{d} per channel", .{try be(u16, b, 22)});
    try r.common("Colour", "{s}, {d} channels (the flattened image is shown)", .{ switch (try be(u16, b, 24)) {
        0 => "bitmap",
        1 => "greyscale",
        2 => "indexed",
        3 => "RGB",
        4 => "CMYK",
        7 => "multichannel",
        8 => "duotone",
        9 => "Lab",
        else => "unknown",
    }, channels });
    var at: usize = 26;
    at += 4 + @as(usize, try be(u32, b, at)); // colour mode data
    const res_len = try be(u32, b, at);
    var p = at + 4;
    const res_end = p + res_len;
    while (p + 12 <= res_end) {
        if (!std.mem.eql(u8, try slice(b, p, 4), "8BIM")) break;
        const id = try be(u16, b, p + 4);
        const name_len = (try slice(b, p + 6, 1))[0];
        var q = p + 6 + 1 + @as(usize, name_len);
        if ((1 + @as(usize, name_len)) % 2 == 1) q += 1;
        const len = try be(u32, b, q);
        const d = try slice(b, q + 4, len);
        switch (id) {
            0x03ed => if (d.len >= 16) {
                const h: f64 = @as(f64, @floatFromInt(try be(u32, d, 0))) / 65536.0;
                const v: f64 = @as(f64, @floatFromInt(try be(u32, d, 8))) / 65536.0;
                // Units: 1 = per inch, 2 = per centimetre.
                if (try be(u16, d, 4) == 2) try r.dpi(h * 2.54, v * 2.54) else try r.dpi(h, v);
            },
            0x040f => try r.common("Colour profile", "embedded ICC, {d} bytes", .{len}),
            0x0422 => try exif(r, d),
            0x0424 => try r.embed("XMP", "{d} bytes", .{len}),
            0x0404 => try r.embed("IPTC", "{d} bytes", .{len}),
            else => {},
        }
        p = q + 4 + len + (len % 2);
    }
    at = res_end;
    // Layers: the layer and mask section's layer count.
    const lm_len = if (version == 2) try be(u64, b, at) else try be(u32, b, at);
    if (lm_len > 0) {
        const li = at + @as(usize, if (version == 2) 8 else 4);
        const off: usize = if (version == 2) 8 else 4;
        const n = try be(i16, b, li + off);
        try r.embed("Layers", "{d}", .{@abs(n)});
    }
}

// PNM ------------------------------------------------------------------------

fn pnm(r: *Reader) Error!void {
    const b = r.b;
    const kind = b[1];
    var vals: [3]u64 = .{ 0, 0, 1 };
    const need: usize = if (kind == '1' or kind == '4') 2 else 3;
    var got: usize = 0;
    var at: usize = 2;
    var comments: std.ArrayList(u8) = .empty;
    if (kind == '7') {
        // PAM: KEY value lines up to ENDHDR.
        var lines = std.mem.splitScalar(u8, b[3..@min(b.len, 4096)], '\n');
        while (lines.next()) |ln| {
            var t = std.mem.tokenizeAny(u8, ln, " \t\r");
            const k = t.next() orelse continue;
            const v = t.next() orelse "";
            if (std.mem.eql(u8, k, "ENDHDR")) break;
            if (std.mem.eql(u8, k, "WIDTH")) vals[0] = std.fmt.parseInt(u64, v, 10) catch 0;
            if (std.mem.eql(u8, k, "HEIGHT")) vals[1] = std.fmt.parseInt(u64, v, 10) catch 0;
            if (std.mem.eql(u8, k, "MAXVAL")) vals[2] = std.fmt.parseInt(u64, v, 10) catch 1;
            if (std.mem.eql(u8, k, "TUPLTYPE")) try r.embed("Tuple type", "{s}", .{try text(r.a, v)});
        }
    } else while (got < need and at < b.len) {
        const ch = b[at];
        if (ch == '#') {
            const end = std.mem.indexOfScalarPos(u8, b, at, '\n') orelse b.len;
            if (comments.items.len > 0) try comments.appendSlice(r.a, " ");
            try comments.appendSlice(r.a, std.mem.trim(u8, b[at + 1 .. end], " \t\r"));
            at = end;
        } else if (std.ascii.isDigit(ch)) {
            var end = at;
            while (end < b.len and std.ascii.isDigit(b[end])) end += 1;
            vals[got] = std.fmt.parseInt(u64, b[at..end], 10) catch 0;
            got += 1;
            at = end;
        } else at += 1;
    }
    try r.size(vals[0], vals[1]);
    const bits = std.math.log2_int_ceil(u64, @max(vals[2] + 1, 2));
    try r.common("Bit depth", "{d} per channel", .{bits});
    try r.common("Colour", "{s}", .{switch (kind) {
        '1', '4' => "bitmap (black and white)",
        '2', '5' => "greyscale",
        '3', '6' => "RGB",
        else => "as its tuple type says",
    }});
    try r.embed("Encoding", "{s}", .{switch (kind) {
        '1', '2', '3' => "plain (ASCII)",
        '7' => "PAM",
        else => "raw (binary)",
    }});
    if (need == 3 or kind == '7') try r.embed("Maximum value", "{d}", .{vals[2]});
    if (comments.items.len > 0) try r.embed("Comment", "{s}", .{try text(r.a, comments.items)});
}

// PIC (Softimage) ------------------------------------------------------------

fn pic(r: *Reader) Error!void {
    const b = r.b;
    const ver: f32 = @bitCast(try be(u32, b, 4));
    try r.embed("Version", "{d:.2}", .{ver});
    const comment = try text(r.a, try slice(b, 8, 80));
    if (comment.len > 0) try r.embed("Comment", "{s}", .{comment});
    try r.size(try be(u16, b, 92), try be(u16, b, 94));
    try r.embed("Pixel aspect", "{d:.3}", .{@as(f32, @bitCast(try be(u32, b, 96)))});
    // Channel packets: chained, size (bits), type, channel mask.
    var at: usize = 104;
    var alpha = false;
    while (at + 4 <= b.len) {
        const chained = b[at];
        if (b[at + 3] & 0x10 != 0) alpha = true;
        at += 4;
        if (chained == 0) break;
    }
    try r.common("Bit depth", "8 per channel", .{});
    try r.common("Colour", "{s}", .{if (alpha) "RGBA" else "RGB"});
}

test "properties of a PNG: its header, resolution, text and profile" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var b: std.ArrayList(u8) = .empty;
    try b.appendSlice(a, "\x89PNG\r\n\x1a\n");
    const chunk = struct {
        fn f(al: Allocator, out: *std.ArrayList(u8), kind: []const u8, d: []const u8) !void {
            var len: [4]u8 = undefined;
            std.mem.writeInt(u32, &len, @intCast(d.len), .big);
            try out.appendSlice(al, &len);
            try out.appendSlice(al, kind);
            try out.appendSlice(al, d);
            try out.appendSlice(al, "\x00\x00\x00\x00");
        }
    }.f;
    try chunk(a, &b, "IHDR", "\x00\x00\x01\x2c\x00\x00\x00\xc8\x08\x06\x00\x00\x00");
    try chunk(a, &b, "pHYs", "\x00\x00\x0b\x13\x00\x00\x0b\x13\x01"); // 2835 per metre: 72 dpi
    try chunk(a, &b, "sRGB", "\x00");
    try chunk(a, &b, "tEXt", "Author\x00Mnemopyx");
    try chunk(a, &b, "IEND", "");
    const p = try properties(a, b.items, Format.sniff(b.items).?);
    const want = [_]Prop{
        .{ .key = "Format", .value = "PNG" },
        .{ .key = "Pixels", .value = "300 × 200" },
        .{ .key = "Bit depth", .value = "8 per channel" },
        .{ .key = "Colour", .value = "RGBA" },
        .{ .key = "Resolution in file", .value = "72 dpi" },
        .{ .key = "Colour profile", .value = "sRGB (perceptual)" },
    };
    for (want, p.common[0..want.len]) |w, g| {
        try std.testing.expectEqualStrings(w.key, g.key);
        try std.testing.expectEqualStrings(w.value, g.value);
    }
    try std.testing.expectEqualStrings("Author", p.embedded[1].key);
    try std.testing.expectEqualStrings("Mnemopyx", p.embedded[1].value);
}

test "a file cut short gives what was read before the cut" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_]Format{ .png, .jpeg, .bmp, .gif, .tga, .psd, .pnm, .pic }) |f| {
        const p = try properties(arena.allocator(), "BM\x00\x00", f);
        try std.testing.expect(p.common.len >= 2);
    }
}
