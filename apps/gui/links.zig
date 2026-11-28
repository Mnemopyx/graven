//! A project's linked files fetched in the background (the owner,
//! 2026-11-28: files distributed separately from the project, such as a
//! font that may not be shipped, are linked by URI and pinned by SHA-256).
//! Each is fetched from its URI, checked against its hash, and kept in the
//! cache by `graven_project.storeLink`; an unpinned one is pinned to what
//! was fetched. The drawing thread starts a fetch, then takes in the
//! outcomes once `poll` says it is done.

const std = @import("std");
const platform = @import("graven_platform");
const graven_project = @import("graven_project");

const Allocator = std.mem.Allocator;

pub const Job = struct {
    key: []const u8,
    uri: []const u8,
    role: graven_project.Role,
    sha256: []const u8,
};

pub const Outcome = struct {
    key: []const u8,
    /// Its hash (hex) when fetched and kept; null when not.
    sha256: ?[]const u8,
    /// Why not, for a person.
    why: []const u8 = "",
};

var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
var jobs: []Job = &.{};
var outcomes: std.ArrayList(Outcome) = .empty;
var cache_root: []const u8 = "";
var io: std.Io = undefined;
var done: std.atomic.Value(bool) = .init(false);
var fetching = false;
var thread: ?std.Thread = null;

/// Starts fetching `todo` into the cache at `cache`; false when a fetch is
/// already under way or none could start.
pub fn start(io_: std.Io, cache: []const u8, todo: []const Job) bool {
    if (fetching or todo.len == 0) return false;
    _ = arena.reset(.free_all);
    outcomes = .empty;
    const a = arena.allocator();
    io = io_;
    cache_root = a.dupe(u8, cache) catch return false;
    jobs = a.alloc(Job, todo.len) catch return false;
    for (todo, jobs) |t, *j| j.* = .{
        .key = a.dupe(u8, t.key) catch return false,
        .uri = a.dupe(u8, t.uri) catch return false,
        .role = t.role,
        .sha256 = a.dupe(u8, t.sha256) catch return false,
    };
    done.store(false, .release);
    fetching = true;
    thread = std.Thread.spawn(.{}, run, .{}) catch {
        fetching = false;
        return false;
    };
    return true;
}

fn run() void {
    defer done.store(true, .release);
    const gpa = std.heap.page_allocator;
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    // The proxies the environment names, as a browser would use them.
    var env_map: std.process.Environ.Map = .init(s);
    for ([_][*:0]const u8{ "https_proxy", "HTTPS_PROXY", "http_proxy", "HTTP_PROXY", "all_proxy", "ALL_PROXY", "no_proxy", "NO_PROXY" }) |k| {
        if (platform.env(k)) |v| env_map.put(std.mem.span(k), v) catch {};
    }
    var client: std.http.Client = .{ .allocator = gpa, .io = io };
    defer client.deinit();
    client.initDefaultProxies(s, &env_map) catch {};
    const a = arena.allocator();
    for (jobs) |j| {
        outcomes.append(a, fetchOne(&client, a, j)) catch return;
    }
}

fn fetchOne(client: *std.http.Client, a: Allocator, j: Job) Outcome {
    const link: graven_project.Link = .{ .key = j.key, .uri = j.uri, .role = j.role, .sha256 = j.sha256 };
    // A file:// link is read where it is (a file on another drive, say).
    var body: std.Io.Writer.Allocating = .init(std.heap.page_allocator);
    defer body.deinit();
    if (std.mem.startsWith(u8, j.uri, "file://")) {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, j.uri["file://".len..], std.heap.page_allocator, .limited(1 << 30)) catch
            return .{ .key = j.key, .sha256 = null, .why = "the file is not there" };
        defer std.heap.page_allocator.free(bytes);
        body.writer.writeAll(bytes) catch return .{ .key = j.key, .sha256 = null, .why = "out of memory" };
    } else {
        const res = client.fetch(.{ .location = .{ .url = j.uri }, .response_writer = &body.writer }) catch
            return .{ .key = j.key, .sha256 = null, .why = "it could not be reached" };
        if (res.status != .ok) return .{ .key = j.key, .sha256 = null, .why = a.dupe(u8, res.status.phrase() orelse "the server refused") catch "the server refused" };
    }
    const hash = graven_project.storeLink(a, io, cache_root, link, body.written()) catch |err| return .{ .key = j.key, .sha256 = null, .why = switch (err) {
        error.HashMismatch => "what was fetched does not match its SHA-256",
        error.CannotWrite => "the cache could not be written",
        error.OutOfMemory => "out of memory",
    } };
    return .{ .key = j.key, .sha256 = hash };
}

/// The outcomes, once the fetch has just finished (valid until the next
/// `start`); null while it runs or when there is none.
pub fn poll() ?[]const Outcome {
    if (!fetching or !done.load(.acquire)) return null;
    fetching = false;
    if (thread) |t| t.join();
    thread = null;
    return outcomes.items;
}

pub fn busy() bool {
    return fetching;
}
