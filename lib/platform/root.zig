//! What differs between the systems Graven runs on, chosen by the build
//! target, in one place (decided 2026-11-20): constants, and the few
//! functions that find things (environment, home, host name, Graven's own
//! folders, font folders, absolute paths). Code elsewhere uses these and
//! does not switch on the OS itself.
//!
//! Folders, by system:
//!
//! | `appDir`   | Linux and others                 | macOS                                  | Windows                    |
//! |------------|----------------------------------|----------------------------------------|----------------------------|
//! | `.config`  | $XDG_CONFIG_HOME/graven, ~/.config/graven | ~/Library/Application Support/Graven | %APPDATA%\Graven (roams) |
//! | `.machine` | as `.config`                     | as `.config`                           | %LOCALAPPDATA%\Graven      |
//! | `.data`    | $XDG_DATA_HOME/graven, ~/.local/share/graven | ~/Library/Application Support/Graven | %LOCALAPPDATA%\Graven |
//! | `.cache`   | $XDG_CACHE_HOME/graven, ~/.cache/graven | ~/Library/Caches/Graven          | %LOCALAPPDATA%\Graven      |

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;

/// The system built for.
pub const os = builtin.os.tag;
pub const is_windows = os == .windows;
pub const is_macos = os == .macos;
/// A short name for the system: "linux", "macos", "windows" ….
pub const name: []const u8 = @tagName(os);
/// The separator between a path's parts.
pub const path_sep = std.fs.path.sep;
/// What an executable's file name ends in.
pub const exe_suffix: []const u8 = if (is_windows) ".exe" else "";
/// The line ending text files written for people use.
pub const newline: []const u8 = if (is_windows) "\r\n" else "\n";
/// Room for a host name.
pub const host_name_max: usize = if (is_windows) 256 else if (@hasDecl(std.posix, "HOST_NAME_MAX")) std.posix.HOST_NAME_MAX else 256;

/// Modifier keys as this system names them, for shortcuts shown.
pub const key_names = struct {
    /// The modifiers as symbols, written straight before the key (the
    /// owner, 2026-11-22): ⌃ Ctrl, ⇧ Shift, ⌥ Alt or Option, ⌘ Cmd (the
    /// Super or Windows key elsewhere).
    pub const cmd: []const u8 = "\u{2318}";
    pub const alt: []const u8 = "\u{2325}";
    pub const ctrl: []const u8 = "\u{2303}";
    pub const shift: []const u8 = "\u{21E7}";
};

/// A monotonic clock, in nanoseconds from an arbitrary start: for timing,
/// not for dates.
pub fn monotonicNs() i128 {
    if (is_windows) {
        const ntdll = std.os.windows.ntdll;
        var qpc: i64 = 0;
        var qpf: i64 = 0;
        _ = ntdll.RtlQueryPerformanceCounter(@ptrCast(&qpc));
        _ = ntdll.RtlQueryPerformanceFrequency(@ptrCast(&qpf));
        if (qpf == 0) return 0;
        return @divTrunc(@as(i128, qpc) * std.time.ns_per_s, qpf);
    }
    var ts: std.posix.timespec = undefined;
    _ = std.posix.system.clock_gettime(.MONOTONIC, &ts);
    return @as(i128, ts.sec) * std.time.ns_per_s + ts.nsec;
}

/// An environment variable; empty counts as unset.
pub fn env(var_name: [*:0]const u8) ?[]const u8 {
    if (os == .wasi or os == .freestanding) return null;
    const v = std.c.getenv(var_name) orelse return null;
    const s = std.mem.span(v);
    return if (s.len == 0) null else s;
}

/// Whether the system has file dialogs of its own; elsewhere they are a
/// program's, if one is installed (`installed`).
pub const has_file_dialogs = os != .linux;

/// Whether any of `programs` is on the path.
pub fn installed(io: std.Io, programs: []const []const u8) bool {
    var it = std.mem.splitScalar(u8, env("PATH") orelse return false, if (is_windows) ';' else ':');
    while (it.next()) |dir| {
        if (dir.len == 0) continue;
        for (programs) |prog| {
            var buf: [std.fs.max_path_bytes]u8 = undefined;
            const full = std.fmt.bufPrint(&buf, "{s}{c}{s}{s}", .{ dir, path_sep, prog, exe_suffix }) catch continue;
            std.Io.Dir.cwd().access(io, full, .{}) catch continue;
            return true;
        }
    }
    return false;
}

/// What the system says of how the user measures.
pub const Measures = union(enum) {
    metric,
    us,
    /// The POSIX name of the locale that decides it ("en_US.UTF-8").
    locale: []const u8,
};

/// Null where it does not say (macOS: not read yet).
pub fn measures() ?Measures {
    switch (os) {
        .windows => {
            const LOCALE_IMEASURE: u32 = 0x0D;
            const LOCALE_RETURN_NUMBER: u32 = 0x20000000;
            var value: u32 = 0;
            // With LOCALE_RETURN_NUMBER the answer is a number written into
            // the buffer: 0 metric, 1 US.
            const n = GetLocaleInfoEx(null, LOCALE_IMEASURE | LOCALE_RETURN_NUMBER, @ptrCast(&value), @sizeOf(u32) / 2);
            if (n == 0) return null;
            return if (value == 1) .us else .metric;
        },
        .macos, .ios => return null,
        else => {
            // LC_ALL wins over LC_MEASUREMENT, which wins over LANG.
            for ([_][*:0]const u8{ "LC_ALL", "LC_MEASUREMENT", "LANG" }) |n| if (env(n)) |v| return .{ .locale = v };
            return null;
        },
    }
}

extern "kernel32" fn GetLocaleInfoEx(name: ?[*:0]const u16, lc_type: u32, data: ?[*]u16, len: c_int) callconv(.winapi) c_int;

/// The user's home folder ($HOME; %USERPROFILE% on Windows).
pub fn home() ?[]const u8 {
    return if (is_windows) env("USERPROFILE") orelse env("HOME") else env("HOME");
}

/// `path` with a leading "~/" (or "~\" on Windows) made the home folder;
/// otherwise as it is.
pub fn expandHome(a: Allocator, path: []const u8) []const u8 {
    if (path.len < 2 or path[0] != '~' or !(path[1] == '/' or (is_windows and path[1] == '\\'))) return path;
    const h = home() orelse return path;
    return std.fs.path.join(a, &.{ h, path[2..] }) catch path;
}

/// This machine's name, into `buf`; empty when it cannot be had.
pub fn hostName(buf: *[host_name_max]u8) []const u8 {
    if (is_windows) {
        const n = env("COMPUTERNAME") orelse return "";
        const k = @min(n.len, buf.len);
        @memcpy(buf[0..k], n[0..k]);
        return buf[0..k];
    }
    if (os == .wasi or !@hasDecl(std.posix, "HOST_NAME_MAX")) return "";
    return std.posix.gethostname(buf[0..std.posix.HOST_NAME_MAX]) catch "";
}

/// Graven's own per-user folders (see the table above).
pub const AppDir = enum {
    /// Settings that follow the user (roaming on Windows).
    config,
    /// Settings for this machine only.
    machine,
    /// What Graven keeps that is not settings (installed fonts' records).
    data,
    /// What can be made again (the font index, the message of the day).
    cache,
    /// This machine's working state, kept across restarts: staged saves,
    /// action logs, transfers not yet finished (`workFolder`).
    state,
};

/// The folder of kind `which`, from `a`; error.NoHome when the variables
/// it is found from are unset.
pub fn appDir(a: Allocator, which: AppDir) ![]u8 {
    if (is_windows) {
        const roaming = env("APPDATA");
        const local = env("LOCALAPPDATA") orelse roaming orelse return error.NoHome;
        return std.fs.path.join(a, &.{ if (which == .config) roaming orelse local else local, "Graven" });
    }
    if (is_macos) {
        const h = home() orelse return error.NoHome;
        return switch (which) {
            .cache => std.fs.path.join(a, &.{ h, "Library", "Caches", "Graven" }),
            else => std.fs.path.join(a, &.{ h, "Library", "Application Support", "Graven" }),
        };
    }
    const xdg: [*:0]const u8, const under_home: []const u8 = switch (which) {
        .config, .machine => .{ "XDG_CONFIG_HOME", ".config" },
        .data => .{ "XDG_DATA_HOME", ".local/share" },
        .cache => .{ "XDG_CACHE_HOME", ".cache" },
        .state => .{ "XDG_STATE_HOME", ".local/state" },
    };
    if (env(xdg)) |x| return std.fs.path.join(a, &.{ x, "graven" });
    return std.fs.path.join(a, &.{ home() orelse return error.NoHome, under_home, "graven" });
}

/// The work folder Graven uses unless the settings name another
/// (`files.work_folder`, Mnemopyx 2026-12-13): fast, local, persistent
/// storage, never RAM-backed, where saves are staged and action logs
/// kept. Linux: `$XDG_STATE_HOME/graven/work` (`~/.local/state`);
/// Windows: `%LOCALAPPDATA%\Graven\work`; macOS: Application Support.
pub fn workFolder(a: Allocator) ![]u8 {
    return appFile(a, .state, "work");
}

/// Another application Graven works with, as each system names it.
pub const App = struct {
    /// Its commands, on a path like Linux's.
    commands: []const []const u8,
    /// Its Flatpak's id.
    flatpak: []const u8,
    /// What its AppImages' names begin with.
    appimages: []const []const u8,
    /// Its executables under a Program Files folder.
    windows: []const []const u8,
    /// Its executables under an Applications folder.
    macos: []const []const u8,
};

pub const FoundApp = struct {
    /// What starts it, its own arguments to follow.
    argv: []const []const u8,
    /// The folder its settings' folder is in.
    config: []const u8,
    /// It runs in a sandbox that sees only folders it is given (`argv`
    /// is `flatpak`'s, the id last).
    flatpak: bool = false,
};

/// `app` on this machine: installed the system's way, else as a Flatpak,
/// else as an AppImage where people keep them; null when it is not there.
/// `chosen`: the program the user named instead.
pub fn findApp(io: std.Io, a: Allocator, app: App, chosen: ?[]const u8) !?FoundApp {
    const cwd = std.Io.Dir.cwd();
    const there = struct {
        fn f(i: std.Io, path: []const u8) bool {
            std.Io.Dir.cwd().access(i, path, .{}) catch return false;
            return true;
        }
    }.f;
    const config = try othersConfig(a);
    if (chosen) |c| return if (there(io, c)) .{ .argv = try a.dupe([]const u8, &.{c}), .config = config } else null;
    if (is_windows) {
        for ([_][*:0]const u8{ "ProgramFiles", "ProgramW6432", "ProgramFiles(x86)", "LOCALAPPDATA" }) |v| for (app.windows) |w| {
            const path = try std.fs.path.join(a, &.{ env(v) orelse continue, w });
            if (there(io, path)) return .{ .argv = try a.dupe([]const u8, &.{path}), .config = config };
        };
        return null;
    }
    const h = home() orelse "";
    if (is_macos) {
        for ([_][]const u8{ "/", h }) |root| for (app.macos) |x| {
            const path = try std.fs.path.join(a, &.{ root, "Applications", x });
            if (there(io, path)) return .{ .argv = try a.dupe([]const u8, &.{path}), .config = config };
        };
        return null;
    }
    var dirs = std.mem.tokenizeScalar(u8, env("PATH") orelse "", ':');
    while (dirs.next()) |d| for (app.commands) |c| {
        const path = try std.fs.path.join(a, &.{ d, c });
        if (there(io, path)) return .{ .argv = try a.dupe([]const u8, &.{path}), .config = config };
    };
    for ([_][]const u8{ "/var/lib/flatpak", try std.fs.path.join(a, &.{ h, ".local/share/flatpak" }) }) |root| {
        if (!there(io, try std.fs.path.join(a, &.{ root, "app", app.flatpak, "current" }))) continue;
        return .{
            .argv = try a.dupe([]const u8, &.{ "flatpak", "run", "--die-with-parent", app.flatpak }),
            .config = try std.fs.path.join(a, &.{ h, ".var/app", app.flatpak, "config" }),
            .flatpak = true,
        };
    }
    for ([_][]const u8{ "Applications", "AppImages", ".local/bin", "bin", "Downloads", "Desktop" }) |d| {
        const path = try std.fs.path.join(a, &.{ h, d });
        var dir = cwd.openDir(io, path, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var it = dir.iterate();
        while (it.next(io) catch null) |e| {
            if (!std.ascii.endsWithIgnoreCase(e.name, ".appimage")) continue;
            for (app.appimages) |x| if (std.ascii.startsWithIgnoreCase(e.name, x))
                return .{ .argv = try a.dupe([]const u8, &.{try std.fs.path.join(a, &.{ path, e.name })}), .config = config };
        }
    }
    return null;
}

/// Where other applications keep their folders of settings.
pub fn othersConfig(a: Allocator) ![]const u8 {
    if (is_windows) return a.dupe(u8, env("APPDATA") orelse return error.NoHome);
    if (is_macos) return std.fs.path.join(a, &.{ home() orelse return error.NoHome, "Library", "Application Support" });
    if (env("XDG_CONFIG_HOME")) |x| return a.dupe(u8, x);
    return std.fs.path.join(a, &.{ home() orelse return error.NoHome, ".config" });
}

/// What kind of storage a folder is on.
pub const Storage = enum {
    /// A disk of this machine's.
    local,
    /// Memory (tmpfs, ramfs, a RAM disk): lost at a restart, and it uses
    /// the memory a large save needs.
    ram,
    /// Across a network (NFS, SMB, a FUSE mount): slow, and its
    /// guarantees are loose.
    network,
    /// Not known here (macOS for now, or the folder unreadable).
    unknown,
};

/// What `folderStorage` found: the storage, and the bytes free there.
pub const StorageCheck = struct {
    storage: Storage = .unknown,
    free: ?u64 = null,
};

/// The storage `path` is on (its nearest existing folder when it does not
/// exist yet), and the room left there.
pub fn folderStorage(path: []const u8) StorageCheck {
    var buf: [4096]u8 = undefined;
    var at = path;
    while (true) {
        if (at.len == 0 or at.len >= buf.len) return .{};
        const r = storageAt(&buf, at);
        if (r) |c| return c;
        at = std.fs.path.dirname(at) orelse return .{};
    }
}

fn storageAt(buf: *[4096]u8, path: []const u8) ?StorageCheck {
    if (os == .linux) {
        @memcpy(buf[0..path.len], path);
        buf[path.len] = 0;
        var st: LinuxStatfs = undefined;
        const rc = std.os.linux.syscall2(.statfs, @intFromPtr(buf), @intFromPtr(&st));
        if (std.os.linux.errno(rc) != .SUCCESS) return null;
        return .{ .storage = linuxStorage(@bitCast(st.f_type)), .free = st.f_bavail * @as(u64, @bitCast(st.f_bsize)) };
    }
    if (is_windows) {
        var wide: [4096:0]u16 = undefined;
        const n = std.unicode.utf8ToUtf16Le(&wide, path) catch return .{};
        wide[n] = 0;
        var root: [300:0]u16 = undefined;
        if (win32.GetVolumePathNameW(&wide, &root, root.len) == 0) return null;
        var free: u64 = 0;
        const has_free = win32.GetDiskFreeSpaceExW(&root, &free, null, null) != 0;
        const storage: Storage = switch (win32.GetDriveTypeW(&root)) {
            2, 3 => .local, // removable, fixed
            4 => .network,
            6 => .ram,
            else => .unknown,
        };
        return .{ .storage = storage, .free = if (has_free) free else null };
    }
    return .{};
}

/// Linux's `struct statfs` on 64-bit targets (asm-generic and x86-64 alike).
const LinuxStatfs = extern struct {
    f_type: i64,
    f_bsize: i64,
    f_blocks: u64,
    f_bfree: u64,
    f_bavail: u64,
    f_files: u64,
    f_ffree: u64,
    f_fsid: [2]i32,
    f_namelen: i64,
    f_frsize: i64,
    f_flags: i64,
    f_spare: [4]i64,
};

/// The storage a Linux file system's magic number names.
pub fn linuxStorage(magic: u64) Storage {
    return switch (magic & 0xffff_ffff) {
        0x01021994, 0x858458f6 => .ram, // tmpfs, ramfs
        0x6969, 0x517b, 0xff534d42, 0xfe534d42, 0x65735546, 0x00c36400, 0x5346414f, 0x01021997, 0x013111a8 => .network, // NFS, SMB, CIFS, SMB2, FUSE, Ceph, AFS, 9P, IBRIX
        else => .local,
    };
}

test "Linux file systems: tmpfs is RAM, NFS and FUSE are network, ext4 local" {
    try testing.expectEqual(Storage.ram, linuxStorage(0x01021994));
    try testing.expectEqual(Storage.network, linuxStorage(0x6969));
    try testing.expectEqual(Storage.network, linuxStorage(0x65735546));
    try testing.expectEqual(Storage.local, linuxStorage(0xEF53));
}

/// What makes a work folder unfit, each a warning to show.
pub const WorkProblem = enum {
    /// It cannot be made, or a file cannot be written in it.
    not_writable,
    /// It is in memory (tmpfs, ramfs, a RAM disk).
    in_memory,
    /// It is across a network.
    on_network,
    /// Under `min_work_free` bytes left.
    little_room,
    /// What it is on could not be told (warned, not refused).
    unknown_storage,
};

/// The room a work folder should have: a large save is staged there whole.
pub const min_work_free: u64 = 1 << 30;

/// What `checkWorkFolder` found.
pub const WorkCheck = struct {
    storage: StorageCheck = .{},
    writable: bool = false,
    problems: std.EnumSet(WorkProblem) = .empty,

    /// Fit for use: writable, on local storage, with room. (Storage not
    /// known is only warned of.)
    pub fn fit(c: WorkCheck) bool {
        var bad = c.problems;
        bad.remove(.unknown_storage);
        return bad.count() == 0;
    }
};

/// Checks `path` as a work folder: made if missing, a file written and
/// removed in it, what it is on, and its room.
pub fn checkWorkFolder(io: std.Io, path: []const u8) WorkCheck {
    var c: WorkCheck = .{ .storage = folderStorage(path) };
    c.writable = probeWritable(io, path);
    if (!c.writable) c.problems.insert(.not_writable);
    switch (c.storage.storage) {
        .local => {},
        .ram => c.problems.insert(.in_memory),
        .network => c.problems.insert(.on_network),
        .unknown => c.problems.insert(.unknown_storage),
    }
    if (c.storage.free) |f| if (f < min_work_free) c.problems.insert(.little_room);
    return c;
}

/// Makes folder `path` and those it is in, as needed. (std's
/// `createDirPath` loops for ever on some paths it cannot make, such as
/// one under /proc.)
pub fn makeFolder(io: std.Io, path: []const u8) bool {
    var i: usize = 0;
    while (i <= path.len) : (i += 1) {
        const end = i == path.len or path[i] == '/' or (is_windows and path[i] == '\\');
        if (!end or i == 0) continue;
        if (is_windows and i == 2 and path[1] == ':') continue;
        std.Io.Dir.cwd().createDir(io, path[0..i], .default_dir) catch |e| switch (e) {
            error.PathAlreadyExists => {},
            // A root it may not make (a share's, a drive's): fine if it
            // is there.
            else => {
                var d = std.Io.Dir.cwd().openDir(io, path[0..i], .{}) catch return false;
                d.close(io);
            },
        };
    }
    return true;
}

fn probeWritable(io: std.Io, path: []const u8) bool {
    if (!makeFolder(io, path)) return false;
    var dir = std.Io.Dir.cwd().openDir(io, path, .{}) catch return false;
    defer dir.close(io);
    const probe = ".graven-probe";
    var f = dir.createFile(io, probe, .{}) catch return false;
    const ok = if (f.writePositionalAll(io, "graven", 0)) |_| true else |_| false;
    f.close(io);
    dir.deleteFile(io, probe) catch return false;
    return ok;
}

/// This running Graven's own folder inside the work folder
/// (`<work>/instances/<random>`), held by an exclusive lock on its `lock`
/// file for as long as Graven runs: two Gravens never share one, and a
/// folder whose lock nobody holds was left by one that ended without
/// closing it (`leftInstances`).
pub const Instance = struct {
    path: []u8,
    lock: std.Io.File,

    pub fn begin(io: std.Io, a: Allocator, work: []const u8) !Instance {
        var r: [8]u8 = undefined;
        io.random(&r);
        const hex = std.fmt.bytesToHex(r, .lower);
        const path = try std.fs.path.join(a, &.{ work, "instances", &hex });
        errdefer a.free(path);
        if (!makeFolder(io, path)) return error.AccessDenied;
        var dir = try std.Io.Dir.cwd().openDir(io, path, .{});
        defer dir.close(io);
        const f = try dir.createFile(io, "lock", .{ .lock = .exclusive, .lock_nonblocking = true });
        return .{ .path = path, .lock = f };
    }

    /// Lets the lock go and removes the folder (what is in it is done
    /// with).
    pub fn end(inst: *Instance, io: std.Io, a: Allocator) void {
        inst.lock.close(io);
        std.Io.Dir.cwd().deleteTree(io, inst.path) catch {};
        a.free(inst.path);
    }
};

/// The instance folders in work folder `work` that no running Graven
/// holds: what they hold (staged saves, logs, transfers) is to be
/// recovered. Each path from `a`.
pub fn leftInstances(io: std.Io, a: Allocator, work: []const u8) ![][]u8 {
    var out: std.ArrayList([]u8) = .empty;
    errdefer {
        for (out.items) |p| a.free(p);
        out.deinit(a);
    }
    const root = try std.fs.path.join(a, &.{ work, "instances" });
    defer a.free(root);
    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch return out.toOwnedSlice(a);
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |e| {
        if (e.kind != .directory) continue;
        const lock_path = try std.fs.path.join(a, &.{ e.name, "lock" });
        defer a.free(lock_path);
        var f = dir.openFile(io, lock_path, .{ .mode = .read_write }) catch continue;
        defer f.close(io);
        const free = f.tryLock(io, .exclusive) catch false;
        if (!free) continue;
        f.unlock(io);
        try out.append(a, try std.fs.path.join(a, &.{ root, e.name }));
    }
    return out.toOwnedSlice(a);
}

test "a work folder is checked, an instance holds its folder, and one left is found" {
    const io = testing.io;
    const a = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const work = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(work);
    const c = checkWorkFolder(io, work);
    try testing.expect(c.writable);
    // An instance's folder is held while it runs.
    var inst = try Instance.begin(io, a, work);
    const held = try leftInstances(io, a, work);
    defer a.free(held);
    try testing.expectEqual(0, held.len);
    // One that ended without closing (its lock let go, its folder left).
    inst.lock.close(io);
    const left = try leftInstances(io, a, work);
    defer {
        for (left) |p| a.free(p);
        a.free(left);
    }
    try testing.expectEqual(1, left.len);
    try testing.expectEqualStrings(inst.path, left[0]);
    a.free(inst.path);
    // A folder that cannot be made is not writable.
    try testing.expect(!checkWorkFolder(io, "/proc/graven-cannot-be-here").writable);
}

/// The path of `file` in Graven's folder of kind `which`.
pub fn appFile(a: Allocator, which: AppDir, file: []const u8) ![]u8 {
    const d = try appDir(a, which);
    defer a.free(d);
    return std.fs.path.join(a, &.{ d, file });
}

/// The OS's per-user font folder, where fonts installed for the user go
/// and every application finds them.
pub fn userFontDir(a: Allocator) ![]u8 {
    if (is_windows) return std.fs.path.join(a, &.{ env("LOCALAPPDATA") orelse return error.NoHome, "Microsoft", "Windows", "Fonts" });
    if (is_macos) return std.fs.path.join(a, &.{ home() orelse return error.NoHome, "Library", "Fonts" });
    if (env("XDG_DATA_HOME")) |x| return std.fs.path.join(a, &.{ x, "fonts" });
    return std.fs.path.join(a, &.{ home() orelse return error.NoHome, ".local", "share", "fonts" });
}

/// A font folder, and whether it is the user's own (else the system's).
pub const FontDir = struct { path: []const u8, user: bool };

/// The font folders of this system, the user's own first.
pub fn fontDirs(a: Allocator) ![]const FontDir {
    var dirs: std.ArrayList(FontDir) = .empty;
    if (userFontDir(a)) |u| try dirs.append(a, .{ .path = u, .user = true }) else |_| {}
    if (is_windows) {
        try dirs.append(a, .{ .path = try std.fs.path.join(a, &.{ env("WINDIR") orelse "C:\\Windows", "Fonts" }), .user = false });
    } else if (is_macos) {
        try dirs.append(a, .{ .path = "/System/Library/Fonts", .user = false });
        try dirs.append(a, .{ .path = "/Library/Fonts", .user = false });
    } else {
        // The older per-user folder, still read by fontconfig.
        if (home()) |h| try dirs.append(a, .{ .path = try std.fs.path.join(a, &.{ h, ".fonts" }), .user = true });
        try dirs.append(a, .{ .path = "/usr/share/fonts", .user = false });
        try dirs.append(a, .{ .path = "/usr/local/share/fonts", .user = false });
    }
    return dirs.items;
}

/// The folders colour (ICC) profiles are kept in on this system, the
/// user's own first: where calibration tools and the system put a
/// screen's profile.
pub fn colourProfileDirs(a: Allocator) ![]const []const u8 {
    var dirs: std.ArrayList([]const u8) = .empty;
    if (is_windows) {
        try dirs.append(a, try std.fs.path.join(a, &.{ env("WINDIR") orelse "C:\\Windows", "System32", "spool", "drivers", "color" }));
    } else if (is_macos) {
        if (home()) |h| try dirs.append(a, try std.fs.path.join(a, &.{ h, "Library", "ColorSync", "Profiles" }));
        try dirs.append(a, "/Library/ColorSync/Profiles");
    } else {
        if (env("XDG_DATA_HOME")) |x| try dirs.append(a, try std.fs.path.join(a, &.{ x, "icc" })) else if (home()) |h| try dirs.append(a, try std.fs.path.join(a, &.{ h, ".local", "share", "icc" }));
        if (home()) |h| try dirs.append(a, try std.fs.path.join(a, &.{ h, ".color", "icc" }));
        try dirs.append(a, "/var/lib/colord/icc");
        try dirs.append(a, "/usr/share/color/icc");
        try dirs.append(a, "/usr/local/share/color/icc");
    }
    return dirs.items;
}

/// Whether the font file at `path` is in one of the user's font folders
/// (by its path alone; nothing is read).
pub fn isUserFontPath(path: []const u8) bool {
    if (is_windows) return std.ascii.findIgnoreCase(path, "\\Microsoft\\Windows\\Fonts\\") != null;
    if (is_macos) return std.mem.indexOf(u8, path, "/Library/Fonts/") != null and !std.mem.startsWith(u8, path, "/Library/") and !std.mem.startsWith(u8, path, "/System/");
    return std.mem.indexOf(u8, path, "/.local/share/fonts/") != null or std.mem.indexOf(u8, path, "/.fonts/") != null;
}

/// Registers the user font file at `path` (in `userFontDir`) with the
/// system, so other applications see it too. On Windows a font copied
/// into the per-user folder is not installed until it is listed under
/// HKCU\Software\Microsoft\Windows NT\CurrentVersion\Fonts (as the
/// Settings app does); it is also loaded for this session and the change
/// announced. Elsewhere the folder is enough: nothing to do.
pub fn registerUserFont(a: Allocator, path: []const u8) !void {
    if (!is_windows) return;
    const w = win32;
    const value = try fontValueName(a, path);
    const name16 = try std.unicode.utf8ToUtf16LeAllocZ(a, value);
    const path16 = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
    const bytes: u32 = @intCast((path16.len + 1) * 2);
    if (w.RegSetKeyValueW(w.HKEY_CURRENT_USER, w.fonts_key, name16.ptr, w.REG_SZ, path16.ptr, bytes) != 0) return error.RegistryFailed;
    _ = w.AddFontResourceW(path16.ptr);
    _ = w.PostMessageW(w.HWND_BROADCAST, w.WM_FONTCHANGE, 0, 0);
}

/// Takes the user font file at `path` off the system's list (Windows; see
/// `registerUserFont`), before it is deleted.
pub fn unregisterUserFont(a: Allocator, path: []const u8) void {
    if (!is_windows) return;
    const w = win32;
    const value = fontValueName(a, path) catch return;
    const name16 = std.unicode.utf8ToUtf16LeAllocZ(a, value) catch return;
    const path16 = std.unicode.utf8ToUtf16LeAllocZ(a, path) catch return;
    _ = w.RemoveFontResourceW(path16.ptr);
    _ = w.RegDeleteKeyValueW(w.HKEY_CURRENT_USER, w.fonts_key, name16.ptr);
    _ = w.PostMessageW(w.HWND_BROADCAST, w.WM_FONTCHANGE, 0, 0);
}

/// The registry value a user font file is listed under: its file name
/// without the extension, marked as Windows marks font values
/// ("Inter-Bold (TrueType)"; OpenType outlines too, as Windows lists them).
pub fn fontValueName(a: Allocator, path: []const u8) ![]u8 {
    // Either separator: the path may be Windows's, read anywhere.
    const base = if (std.mem.lastIndexOfAny(u8, path, "/\\")) |k| path[k + 1 ..] else path;
    const stem = base[0 .. base.len - std.fs.path.extension(base).len];
    return std.fmt.allocPrint(a, "{s} (TrueType)", .{stem});
}

/// What registering fonts needs from Windows.
const win32 = if (is_windows) struct {
    const HKEY = *opaque {};
    const HWND = ?*opaque {};
    const HKEY_CURRENT_USER: HKEY = @ptrFromInt(0x80000001);
    const HWND_BROADCAST: HWND = @ptrFromInt(0xffff);
    const REG_SZ: u32 = 1;
    const WM_FONTCHANGE: u32 = 0x001D;
    const fonts_key = std.unicode.utf8ToUtf16LeStringLiteral("Software\\Microsoft\\Windows NT\\CurrentVersion\\Fonts");
    extern "advapi32" fn RegSetKeyValueW(key: HKEY, sub: [*:0]const u16, name: [*:0]const u16, kind: u32, data: ?*const anyopaque, size: u32) callconv(.winapi) i32;
    extern "advapi32" fn RegDeleteKeyValueW(key: HKEY, sub: [*:0]const u16, name: [*:0]const u16) callconv(.winapi) i32;
    extern "gdi32" fn AddFontResourceW(file: [*:0]const u16) callconv(.winapi) c_int;
    extern "gdi32" fn RemoveFontResourceW(file: [*:0]const u16) callconv(.winapi) c_int;
    extern "user32" fn PostMessageW(wnd: HWND, msg: u32, wp: usize, lp: isize) callconv(.winapi) c_int;
    extern "kernel32" fn GetVolumePathNameW(path: [*:0]const u16, root: [*:0]u16, len: u32) callconv(.winapi) c_int;
    extern "kernel32" fn GetDriveTypeW(root: [*:0]const u16) callconv(.winapi) u32;
    extern "kernel32" fn GetDiskFreeSpaceExW(root: [*:0]const u16, free: ?*u64, total: ?*u64, total_free: ?*u64) callconv(.winapi) c_int;
} else struct {};

test "a user font's registry value is named for its file" {
    const n = try fontValueName(testing.allocator, "C:\\Users\\t\\AppData\\Local\\Microsoft\\Windows\\Fonts\\Inter-Bold.ttf");
    defer testing.allocator.free(n);
    try testing.expectEqualStrings("Inter-Bold (TrueType)", n);
}

/// `path` made absolute, its links followed, from `a`; null when it does
/// not lead to a file.
pub fn absolutePath(io: std.Io, a: Allocator, path: []const u8) ?[:0]u8 {
    return std.Io.Dir.cwd().realPathFileAlloc(io, path, a) catch null;
}

/// Where `path`, a file or folder that comes with the program (`examples`),
/// is: as named, from the folder the program was started in, else beside
/// the program (a release unpacked anywhere, started from anywhere). As
/// named when it is in neither. In `a`, or `path` itself.
pub fn shipped(io: std.Io, a: Allocator, path: []const u8) []const u8 {
    if (std.fs.path.isAbsolute(path)) return path;
    if (std.Io.Dir.cwd().access(io, path, .{})) |_| return path else |_| {}
    const dir = std.process.executableDirPathAlloc(io, a) catch return path;
    const beside = std.fs.path.join(a, &.{ dir, path }) catch return path;
    std.Io.Dir.cwd().access(io, beside, .{}) catch return path;
    return beside;
}

const testing = std.testing;

test "Graven's folders end in its own name" {
    if (home() == null and !is_windows) return error.SkipZigTest;
    const a = testing.allocator;
    inline for (.{ AppDir.config, AppDir.machine, AppDir.data, AppDir.cache, AppDir.state }) |w| {
        const d = try appDir(a, w);
        defer a.free(d);
        try testing.expect(std.ascii.endsWithIgnoreCase(d, "graven"));
    }
    const f = try appFile(a, .cache, "motd");
    defer a.free(f);
    try testing.expect(std.mem.endsWith(u8, f, "motd"));
}

test "a program on the path" {
    if (is_windows) return;
    try std.testing.expect(installed(std.testing.io, &.{ "no-such-program", "sh" }));
    try std.testing.expect(!installed(std.testing.io, &.{"no-such-program"}));
}

test "a path from home" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("/abs/x", expandHome(a, "/abs/x"));
    try testing.expectEqualStrings("~x", expandHome(a, "~x"));
    if (home()) |h| try testing.expect(std.mem.startsWith(u8, expandHome(a, "~/fonts"), h));
}

test "user font paths" {
    if (is_windows or is_macos) return error.SkipZigTest;
    try testing.expect(isUserFontPath("/home/u/.local/share/fonts/A.ttf"));
    try testing.expect(isUserFontPath("/home/u/.fonts/A.ttf"));
    try testing.expect(!isUserFontPath("/usr/share/fonts/truetype/A.ttf"));
}

test "the monotonic clock goes forward" {
    const t0 = monotonicNs();
    const t1 = monotonicNs();
    try testing.expect(t1 >= t0);
}

test "an absolute path" {
    const io = std.testing.io;
    const p = absolutePath(io, testing.allocator, "build.zig") orelse return error.SkipZigTest;
    defer testing.allocator.free(p);
    try testing.expect(std.fs.path.isAbsolute(p));
    try testing.expect(absolutePath(io, testing.allocator, "no/such/file") == null);
}

test "a host name, or nothing" {
    var buf: [host_name_max]u8 = undefined;
    _ = hostName(&buf);
}
