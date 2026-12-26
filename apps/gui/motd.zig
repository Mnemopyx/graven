//! The message of the day on the start screen: news for this version of
//! Graven, fetched from a URL (by default the repository's
//! `motd/<version>.md`) at most once a day, cached on this machine, and
//! shown from the cache at once. Until there is one, a built-in message.
//!
//! The fetch is a job on a lane (`lib/jobs`), through the environment's
//! proxies; the start screen calls `poll` each frame to pick up what it
//! brought. `GRAVEN_MOTD_URL` names another URL (`{version}` and `{lang}`
//! in it are replaced), or `none` for no fetching.
//!
//! By language (the owner, 2026-12-02): the message is written in US
//! English as `<version>.md`; where a language says it differently, a
//! whole message of its own sits beside it, `<version>.en-001.md` for
//! British and Commonwealth spelling. The fetch goes down the interface
//! language's chain (en-GB: `.en-GB`, `.en-001`, then none) and takes the
//! first that is there; it is cached per version and language.
//!
//! The cache: `$XDG_CACHE_HOME/graven/motd/<version>.md` (else
//! `~/.cache/graven/…`; on macOS `~/Library/Caches/Graven/motd/`, on
//! Windows `%LOCALAPPDATA%\Graven\motd\`).

const std = @import("std");
const builtin = @import("builtin");

const Allocator = std.mem.Allocator;

pub const default_url = "https://raw.githubusercontent.com/mnemopyx/graven/main/motd/{version}{lang}.md";

/// What shows before any message has been fetched.
pub const builtin_text =
    \\# Welcome to Graven
    \\
    \\Set text, symbols and legends from Unicode glyphs, and make them as exact vector geometry: SVG, 3MF for color printing, STEP.
    \\
    \\Start a canvas on the right, in millimeters or inches, or open a document. Legends are typed in LaTeX as KaTeX takes it (math between dollars); ⌃\ edits an equation or a tile's text in place on the canvas.
    \\
    \\News for this version shows here once it has been fetched.
;

/// Where the message shown came from.
pub const Source = enum { builtin, cache, fetched };

var gpa: Allocator = undefined;
var io: std.Io = undefined;
var text_owned: ?[]u8 = null;
var source: Source = .builtin;
var cache_path: ?[]u8 = null;
var fetching = false;
var lane: ?jobs.Lane(Fetch) = null;

const jobs = @import("graven_jobs");
const platform = @import("graven_platform");
const env = platform.env;

fn cacheDir(a: Allocator) ![]u8 {
    return platform.appFile(a, .cache, "motd");
}

/// Shows the cached message for `version` in language `lang` (its tag,
/// "en-GB"), if there is one, and fetches a newer one when the cache is
/// missing or a day old, trying `chain` in order: the language's
/// catalogues' tags ("en-GB", "en-001"), then the US English message.
pub fn start(host: *jobs.Host, version: []const u8, lang: []const u8, chain: []const []const u8) void {
    gpa = host.gpa;
    io = host.io;
    const dir = cacheDir(gpa) catch return;
    defer gpa.free(dir);
    const name = if (lang.len == 0 or std.mem.eql(u8, lang, "en-US") or std.mem.eql(u8, lang, "en"))
        std.fmt.allocPrint(gpa, "{s}.md", .{version}) catch return
    else
        std.fmt.allocPrint(gpa, "{s}.{s}.md", .{ version, lang }) catch return;
    defer gpa.free(name);
    cache_path = std.fs.path.join(gpa, &.{ dir, name }) catch return;
    var stale = true;
    if (std.Io.Dir.cwd().readFileAlloc(io, cache_path.?, gpa, .limited(64 << 10))) |bytes| {
        text_owned = bytes;
        source = .cache;
        if (std.Io.Dir.cwd().statFile(io, cache_path.?, .{})) |st| {
            const now = std.Io.Clock.real.now(io);
            const age_s = @divTrunc(now.nanoseconds - st.mtime.nanoseconds, std.time.ns_per_s);
            stale = age_s > std.time.s_per_day;
        } else |_| {}
    } else |_| {}
    if (!stale) return;
    const pattern = env("GRAVEN_MOTD_URL") orelse default_url;
    if (std.mem.eql(u8, pattern, "none")) return;
    const with_version = std.mem.replaceOwned(u8, gpa, pattern, "{version}", version) catch return;
    defer gpa.free(with_version);
    var work: Fetch = .{ .arena = .init(gpa), .urls = &.{}, .cache = "" };
    addresses(&work, with_version, chain) catch return work.deinit();
    if (lane == null) lane = .init(host);
    _ = lane.?.post(work) catch return;
    fetching = true;
}

/// The URLs to try, in order (the language's chain): the first there wins.
fn addresses(w: *Fetch, with_version: []const u8, chain: []const []const u8) !void {
    const a = w.arena.allocator();
    w.cache = try a.dupe(u8, cache_path.?);
    var urls: std.ArrayList([]const u8) = .empty;
    if (std.mem.indexOf(u8, with_version, "{lang}") != null) {
        var suffix_buf: [32]u8 = undefined;
        for (chain) |t| {
            const suffix = std.fmt.bufPrint(&suffix_buf, ".{s}", .{t}) catch continue;
            try urls.append(a, try std.mem.replaceOwned(u8, a, with_version, "{lang}", suffix));
        }
        try urls.append(a, try std.mem.replaceOwned(u8, a, with_version, "{lang}", ""));
    } else try urls.append(a, try a.dupe(u8, with_version));
    w.urls = urls.items;
}

const Fetch = struct {
    arena: std.heap.ArenaAllocator,
    urls: []const []const u8,
    /// Where it is kept for next time.
    cache: []const u8,

    pub const name = "news";
    /// The message; null: there is none to be had.
    pub const Result = ?[]u8;

    pub fn run(w: *Fetch, t: *jobs.Task) !Result {
        const a = w.arena.allocator();
        const h = t.host;
        // The proxies the environment names, as a browser would use them.
        var env_map: std.process.Environ.Map = .init(a);
        for ([_][*:0]const u8{ "https_proxy", "HTTPS_PROXY", "http_proxy", "HTTP_PROXY", "all_proxy", "ALL_PROXY", "no_proxy", "NO_PROXY" }) |k| {
            if (env(k)) |v| env_map.put(std.mem.span(k), v) catch {};
        }
        var client: std.http.Client = .{ .allocator = h.gpa, .io = h.io };
        defer client.deinit();
        client.initDefaultProxies(a, &env_map) catch {};
        var out: std.Io.Writer.Allocating = .init(h.gpa);
        defer out.deinit();
        // Down the chain: a language's own message where there is one.
        const body = for (w.urls) |u| {
            out.clearRetainingCapacity();
            try t.outside("waiting for the news server");
            const res = client.fetch(.{ .location = .{ .url = u }, .response_writer = &out.writer }) catch return null;
            try t.back();
            if (res.status == .ok) break out.written();
            if (res.status != .not_found) return null;
        } else return null;
        if (body.len == 0 or body.len > 64 << 10 or !std.unicode.utf8ValidateSlice(body)) return null;
        if (std.fs.path.dirname(w.cache)) |d| std.Io.Dir.cwd().createDirPath(h.io, d) catch {};
        std.Io.Dir.cwd().writeFile(h.io, .{ .sub_path = w.cache, .data = body }) catch {};
        return try h.gpa.dupe(u8, body);
    }

    pub fn deinit(w: *Fetch) void {
        w.arena.deinit();
    }

    pub fn drop(r: *Result) void {
        if (r.*) |x| gpa.free(x);
    }
};

/// Takes in what the fetch brought, once it is done. True when it has
/// just finished, either way (redraw).
pub fn poll() bool {
    if (!fetching) return false;
    const d = lane.?.take() orelse return false;
    fetching = false;
    // Done either way: what the screen says about it changes.
    const got = (d.result catch return true) orelse return true;
    if (text_owned) |old| gpa.free(old);
    text_owned = got;
    source = .fetched;
    return true;
}

/// Whether a fetch is still under way.
pub fn busy() bool {
    return fetching;
}

/// The message to show, Markdown-ish: a `# ` line is a heading, a blank
/// line ends a paragraph.
pub fn text() []const u8 {
    return text_owned orelse builtin_text;
}

pub fn from() Source {
    return if (text_owned == null) .builtin else source;
}

/// At the end, before the host it works on: a fetch under way is waited for.
pub fn deinit() void {
    if (lane) |*l| l.deinit();
    lane = null;
    forget();
}

/// The message let go, to `start` with another: a fetch under way is not
/// wanted, nor waited for.
pub fn forget() void {
    if (lane) |*l| l.cancel();
    if (text_owned) |t| gpa.free(t);
    if (cache_path) |p| gpa.free(p);
    text_owned = null;
    cache_path = null;
    source = .builtin;
    fetching = false;
}
