//! The sandbox of a window. The pid of the client comes from the
//! unreliable_pid event of river. kwm finds the sandbox of that process from
//! its cgroup, in /proc/<pid>/cgroup:
//!
//! - The sandbox launcher starts each run in a systemd scope below the slice
//!   "sandbox-<name>.slice". The program cannot change its cgroup, because it
//!   has no access to /sys/fs/cgroup or to systemd. The color and the GTK
//!   theme come from `config_path`. This also works when the pid is not the
//!   pid of the program, for example the Sentry of gVisor.
//! - If `config_path` exists, a process in no sandbox slice is on the host.
//!   Its name is "host", and its color is the color of the "host" block of
//!   `config_path`. Without `config_path`, the process has no sandbox and no
//!   label.
//!
//! kwm does not read the environment of the process. The program can change
//! it. SANDBOX_NAME and SANDBOX_COLOR are only for the programs in the
//! sandbox, for example the shell prompt.
//!
//! kwm then verifies the cgroup with a second source: the Wayland security
//! context of the client (wp_security_context_v1). The sandbox launcher
//! gives each sandbox a Wayland socket with a security context: the engine
//! `engine` and the app ID <name>. The compositor knows the clients of that
//! socket, and a client cannot change its security context. river sends it
//! to kwm (protocol/river-window-security-context-v1.xml).
//! `verify` compares the two sources:
//!
//! - A process in the sandbox <name> must have the security context of
//!   <name>.
//! - A process on the host, or a process whose cgroup kwm cannot read, must
//!   have no security context.
//!
//! The bar, the title bar, the border and the label of the window then show
//! the sandbox. A window on the host shows no name: only its border has the
//! color of the host. Refer to sandbox_label.zig.
//!
//! When the two sources do not agree, the window shows a red warning
//! "!!! <name>" in place of the name, and its tooltip tells what each source
//! gives. Examples: a program of a sandbox with the Wayland socket of the
//! host, or a run without a scope (SANDBOX_NO_SCOPE) that opens a window. A
//! river without that protocol gives no security contexts: then each window
//! of a sandbox shows the warning, because kwm cannot verify its cgroup.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const fmt = std.fmt;
const Io = std.Io;
const mem = std.mem;
const testing = std.testing;

const posix = @import("posix");


/// The color of a sandbox without a valid color in `config_path`.
pub const default_color: u32 = 0xc01c28ff;

/// The configuration of the sandboxes, from the NixOS module of the sandbox
/// launcher:
///
///     {"host": {"color": "#rrggbb"},
///      "environments": {"<name>": {"color": "#rrggbb", "gtkTheme": "...",
///                                  "gtkThemeDark": "..."}}}
///
/// gtkThemeDark is the GTK theme of a sandbox that follows the color scheme
/// of the host: kwm uses it when the host prefers dark. Refer to
/// `gtk_theme_of`.
pub const config_path = "/etc/sandboxes/config.json";

/// The paths that `read` uses. The tests of kwm replace them with
/// KWM_TEST_SANDBOX_PROC (a directory with <pid>/cgroup files) and
/// KWM_TEST_SANDBOX_CONFIG (a configuration file): refer to `test_hooks`.
pub var proc_root: []const u8 = "/proc";
pub var config_file: [:0]const u8 = config_path;

/// The test hooks from the environment of kwm. The values stay valid while
/// kwm runs.
pub fn test_hooks(proc: ?[]const u8, config: ?[:0]const u8) void {
    if (proc) |p| proc_root = p;
    if (config) |c| config_file = c;
}

/// The size of the buffer that `read` needs: the cgroup file, the
/// configuration file and the memory to parse the configuration. The
/// configuration of the sandboxes of mzde has all options of each sandbox:
/// 12 KB for 10 sandboxes, 44 KB in the VM test of mzde.
pub const buffer_size = 256 * 1024;
const cgroup_max = 4 * 1024;
const config_max = 188 * 1024;
const parse_max = buffer_size - cgroup_max - config_max;


/// The sandbox values of a process. The slices point into the buffer of
/// `read`.
pub const Info = struct {
    name: []const u8,
    /// 0xRRGGBBAA.
    color: u32,
    gtk_theme: ?[]const u8 = null,
    /// The GTK theme of the sandbox when the host prefers dark. null: the
    /// sandbox does not follow the color scheme of the host.
    gtk_theme_dark: ?[]const u8 = null,
    /// The process is in no sandbox slice. A sandbox has a slice, also a
    /// sandbox with the name "host".
    host: bool = false,

    /// The window shows the sandbox name: in its label, its title bar and
    /// the bar. A window on the host shows no name.
    pub fn has_label(self: Info) bool {
        return !self.host;
    }
};


/// Read the sandbox of the process `pid`. The result points into `buffer`,
/// which has `buffer_size` bytes. null: kwm cannot read the cgroup of the
/// process, or the process is in no sandbox and there is no `config_path`.
pub fn read(pid: i32, buffer: *[buffer_size]u8) ?Info {
    if (pid <= 0) return null;

    var path_buffer: [4096]u8 = undefined;
    const path = fmt.bufPrintSentinel(&path_buffer, "{s}/{}/cgroup", .{ proc_root, pid }, 0) catch return null;
    const cgroup = read_file(path, buffer[0..cgroup_max]) orelse return null;

    var json = read_file(config_file, buffer[cgroup_max..][0..config_max]);
    // A file that fills the buffer is cut. Its JSON text is not valid.
    if (json) |text| {
        if (text.len == config_max) {
            std.log.scoped(.sandbox).warn("{s} has {} bytes or more: the colors of the sandboxes are lost", .{ config_path, config_max });
            json = "";
        }
    }

    var fba: std.heap.FixedBufferAllocator = .init(buffer[cgroup_max + config_max ..]);
    return resolve(fba.allocator(), cgroup, json);
}


/// The sandbox of a process, from the contents of its /proc/<pid>/cgroup
/// and the JSON text of `config_path` (null: there is no file).
///
/// - A process in "sandbox-<name>.slice" is in the sandbox <name>, with the
///   color and the GTK theme of the sandbox in `json`. A sandbox that is not
///   in `json` has the default color.
/// - Another process is on the host, with the color of the "host" block of
///   `json`. null: there is no `json`.
///
/// The result points into `cgroup` and into the memory of `allocator`.
pub fn resolve(allocator: mem.Allocator, cgroup: []const u8, json: ?[]const u8) ?Info {
    if (parse_cgroup(cgroup)) |name| {
        var info: Info = .{ .name = name, .color = default_color };
        if (parse_config(allocator, json orelse "", name)) |environment| {
            info.color = color_of(environment);
            info.gtk_theme = environment.gtkTheme;
            info.gtk_theme_dark = environment.gtkThemeDark;
        }
        return info;
    }

    var info: Info = .{ .name = "host", .color = default_color, .host = true };
    if (parse_config(allocator, json orelse return null, "host")) |host| {
        info.color = color_of(host);
    }
    return info;
}


/// The Wayland security context of the client of a window, from river. A
/// value that the sandbox engine did not set is null.
pub const SecurityContext = struct {
    engine: ?[]const u8 = null,
    app_id: ?[]const u8 = null,
    instance_id: ?[]const u8 = null,
};

/// What the compositor tells about the security context of a client.
pub const Wayland = union(enum) {
    /// The compositor does not give the security contexts.
    unknown,
    /// The client has no security context.
    none,
    context: SecurityContext,
};

/// The sandbox engine of the sandbox launcher of mzde, in its security
/// contexts (sandboxes/src/wayland.rs of mzde).
pub const engine = "mzde.sandboxes";

/// The color of the warning of a window whose cgroup and security context
/// do not agree. It is not dim when the window does not have the focus.
pub const warning_color: u32 = 0xff0000ff;


/// The cgroup (`info`, null: kwm cannot read it) and the Wayland security
/// context of a client agree. Refer to the description at the top of this
/// file.
pub fn verify(info: ?Info, wayland: Wayland) bool {
    const sandbox_info = info orelse return wayland != .context;
    if (sandbox_info.host) return wayland != .context;

    const context = switch (wayland) {
        .context => |c| c,
        .unknown, .none => return false,
    };
    const context_engine = context.engine orelse return false;
    const app_id = context.app_id orelse return false;
    return mem.eql(u8, context_engine, engine) and mem.eql(u8, app_id, sandbox_info.name);
}


/// Write the label of a window whose two sources do not agree: "!!!" and
/// the sandbox name that each source gives. Two different names have "≠"
/// between them.
pub fn write_warning_label(w: *Io.Writer, info: ?Info, wayland: Wayland) !void {
    try w.writeAll("!!!");
    const cgroup_name: ?[]const u8 = if (info) |i| (if (i.host) null else i.name) else null;
    if (cgroup_name) |name| try w.print(" {s}", .{ name });

    const context = switch (wayland) {
        .context => |c| c,
        .unknown, .none => return,
    };
    if (cgroup_name) |name| {
        if (context.app_id) |app_id| if (mem.eql(u8, app_id, name)) return;
        try w.writeAll(" \u{2260}");
    }
    try w.writeByte(' ');
    try write_value(w, context.app_id orelse "?", label_max);
}


/// Write the tooltip of a window whose two sources do not agree: what each
/// source gives. `pid` is the process of the client.
pub fn write_warning(w: *Io.Writer, info: ?Info, wayland: Wayland, pid: i32) !void {
    try w.writeAll("!!! kwm cannot verify the sandbox of this window\n\n");

    try w.print("cgroup of process {}: ", .{ pid });
    if (info) |i| {
        if (i.host) {
            try w.writeAll("host, in no sandbox slice\n");
        } else {
            try w.print("sandbox {s}\n", .{ i.name });
        }
    } else {
        try w.writeAll("unknown, kwm cannot read it\n");
    }

    try w.writeAll("Wayland security context: ");
    switch (wayland) {
        .unknown => try w.writeAll("unknown, the compositor does not give it"),
        .none => try w.writeAll("none"),
        .context => |c| {
            try w.writeAll("app ID ");
            try write_value(w, c.app_id orelse "(none)", tooltip_max);
            try w.writeAll(", engine ");
            try write_value(w, c.engine orelse "(none)", tooltip_max);
            try w.writeAll(", instance ");
            try write_value(w, c.instance_id orelse "(none)", tooltip_max);
        },
    }
}

const label_max = 32;
const tooltip_max = 64;

/// Write a value of a security context. A program on the host can give any
/// text: write at most `max` bytes, and "?" for each byte that is not
/// printable ASCII.
fn write_value(w: *Io.Writer, value: []const u8, max: usize) !void {
    for (value[0..@min(value.len, max)]) |c| {
        try w.writeByte(if (c > ' ' and c < 0x7f) c else '?');
    }
    if (value.len > max) try w.writeAll("...");
}


/// Read the file `path` into `buffer`. A longer file is cut at the size of
/// `buffer`.
fn read_file(path: [*:0]const u8, buffer: []u8) ?[]const u8 {
    const fd = posix.openZ(path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0) catch return null;
    defer posix.close(fd);

    var len: usize = 0;
    while (len < buffer.len) {
        const n = posix.read(fd, buffer[len..]) catch return null;
        if (n == 0) break;
        len += n;
    }
    return buffer[0..len];
}


/// Find the sandbox name in the contents of /proc/<pid>/cgroup. kwm reads
/// only the line of cgroup v2, "0::<path>". The name comes from the first
/// path component "sandbox-<name>.slice". A name has only the characters
/// a-z, 0-9 and "_".
pub fn parse_cgroup(contents: []const u8) ?[]const u8 {
    var lines = mem.tokenizeScalar(u8, contents, '\n');
    while (lines.next()) |line| {
        if (!mem.startsWith(u8, line, "0::")) continue;

        var components = mem.tokenizeScalar(u8, line[3..], '/');
        while (components.next()) |component| {
            const prefix = "sandbox-";
            const suffix = ".slice";
            if (!mem.startsWith(u8, component, prefix)) continue;
            if (!mem.endsWith(u8, component, suffix)) continue;
            if (component.len <= prefix.len + suffix.len) continue;

            const name = component[prefix.len .. component.len - suffix.len];
            if (valid_name(name)) return name;
        }
    }
    return null;
}


fn valid_name(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |c| {
        switch (c) {
            'a'...'z', '0'...'9', '_' => {},
            else => return false,
        }
    }
    return true;
}


const Environment = struct {
    color: ?[]const u8 = null,
    gtkTheme: ?[]const u8 = null,
    gtkThemeDark: ?[]const u8 = null,
};


/// The GTK theme of a window of a sandbox: `dark` when the host prefers dark
/// and the sandbox has a dark theme, else `light`. The programs in the
/// sandbox select their scheme from the same color scheme of the host.
pub fn gtk_theme_of(light: ?[]const u8, dark: ?[]const u8, prefer_dark: bool) ?[]const u8 {
    if (prefer_dark) {
        if (dark) |name| return name;
    }
    return light;
}


/// The values of the sandbox `name` in the JSON text of `config_path`. The
/// name "host" gives the "host" block. No sandbox can have that name.
/// null: the text is not valid, or it does not have the sandbox.
pub fn parse_config(allocator: mem.Allocator, json: []const u8, name: []const u8) ?Environment {
    const Config = struct {
        environments: std.json.ArrayHashMap(Environment) = .{},
        host: ?Environment = null,
    };
    const config = std.json.parseFromSliceLeaky(Config, allocator, json, .{
        .ignore_unknown_fields = true,
    }) catch return null;
    if (mem.eql(u8, name, "host")) return config.host;
    return config.environments.map.get(name);
}


/// The color of a block of `config_path`. A block without a valid color has
/// the default color.
fn color_of(environment: Environment) u32 {
    const color = environment.color orelse return default_color;
    return parse_color(color) orelse default_color;
}


/// "#rrggbb" to 0xRRGGBBff.
pub fn parse_color(value: []const u8) ?u32 {
    if (value.len != 7 or value[0] != '#') return null;
    const rgb = fmt.parseInt(u32, value[1..], 16) catch return null;
    return (rgb << 8) | 0xff;
}


/// The color of a sandbox for a window without the focus: the same hue, with
/// half of the brightness.
pub fn dim(color: u32) u32 {
    const r = (color >> 24) & 0xff;
    const g = (color >> 16) & 0xff;
    const b = (color >> 8) & 0xff;
    return ((r / 2) << 24) | ((g / 2) << 16) | ((b / 2) << 8) | (color & 0xff);
}


/// The color of the name of a sandbox: dim when the window does not have the
/// focus. A warning is never dim.
pub fn name_color(color: u32, focused: bool, warning: bool) u32 {
    return if (focused or warning) color else dim(color);
}


/// Black or white, the text color with the most contrast on `color`.
pub fn text_color(color: u32) u32 {
    const r = (color >> 24) & 0xff;
    const g = (color >> 16) & 0xff;
    const b = (color >> 8) & 0xff;
    // The luma of ITU-R BT.601, times 1000.
    const luma = 299 * r + 587 * g + 114 * b;
    return if (luma > 140 * 1000) 0x000000ff else 0xffffffff;
}


test "parse_cgroup: the slice of a sandbox scope" {
    const cgroup = "0::/user.slice/user-1000.slice/user@1000.service/sandbox.slice/sandbox-work.slice/sandbox-work-1234-5678.scope\n";
    try testing.expectEqualStrings("work", parse_cgroup(cgroup).?);
}

test "parse_cgroup: no sandbox slice" {
    try testing.expectEqual(@as(?[]const u8, null), parse_cgroup("0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-foot-1.scope\n"));
    try testing.expectEqual(@as(?[]const u8, null), parse_cgroup("0::/user.slice/user@1000.service/sandbox.slice/x.scope\n"));
    try testing.expectEqual(@as(?[]const u8, null), parse_cgroup(""));
}

test "parse_cgroup: only the cgroup v2 line" {
    try testing.expectEqual(@as(?[]const u8, null), parse_cgroup("1:name=systemd:/sandbox.slice/sandbox-work.slice/a.scope\n"));
    const mixed = "1:name=systemd:/sandbox-old.slice\n0::/sandbox.slice/sandbox-new.slice/a.scope\n";
    try testing.expectEqualStrings("new", parse_cgroup(mixed).?);
}

test "parse_cgroup: a bad name does not match" {
    try testing.expectEqual(@as(?[]const u8, null), parse_cgroup("0::/sandbox.slice/sandbox-.slice/a.scope\n"));
    try testing.expectEqual(@as(?[]const u8, null), parse_cgroup("0::/sandbox.slice/sandbox-Work.slice/a.scope\n"));
    try testing.expectEqual(@as(?[]const u8, null), parse_cgroup("0::/sandbox-work.scope\n"));
    // A dash in the slice name means a slice below a slice. The next
    // component gives the name.
    try testing.expectEqualStrings("my_box2", parse_cgroup("0::/sandbox-a-b.slice/sandbox-my_box2.slice/a.scope").?);
}

test "parse_config: the color and the GTK theme of a sandbox" {
    const json =
        \\{"version": 1, "environments": {
        \\  "work": {"color": "#3a7d44", "gtkTheme": "win-classic-sandbox-work", "network": "full",
        \\    "gtkThemeDark": "win-classic-sandbox-work-dark"},
        \\  "tmp": {"color": "#c01c28", "gtkTheme": null}
        \\}}
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const work = parse_config(arena.allocator(), json, "work").?;
    try testing.expectEqualStrings("#3a7d44", work.color.?);
    try testing.expectEqualStrings("win-classic-sandbox-work", work.gtkTheme.?);
    try testing.expectEqualStrings("win-classic-sandbox-work-dark", work.gtkThemeDark.?);

    const tmp = parse_config(arena.allocator(), json, "tmp").?;
    try testing.expectEqual(@as(?[]const u8, null), tmp.gtkTheme);
    try testing.expectEqual(@as(?[]const u8, null), tmp.gtkThemeDark);

    try testing.expectEqual(@as(?Environment, null), parse_config(arena.allocator(), json, "other"));
    try testing.expectEqual(@as(?Environment, null), parse_config(arena.allocator(), "not json", "work"));
    // This text has no host block.
    try testing.expectEqual(@as(?Environment, null), parse_config(arena.allocator(), json, "host"));
}

test "parse_config: the host block" {
    const json =
        \\{"host": {"color": "#f29718"}, "environments": {
        \\  "work": {"color": "#000000"}
        \\}}
    ;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const host = parse_config(arena.allocator(), json, "host").?;
    try testing.expectEqualStrings("#f29718", host.color.?);
    try testing.expectEqual(@as(?[]const u8, null), host.gtkTheme);
}

const test_config =
    \\{"host": {"color": "#808080"}, "environments": {
    \\  "work": {"color": "#3a7d44", "gtkTheme": "win-classic-sandbox-work",
    \\    "gtkThemeDark": "win-classic-sandbox-work-dark"},
    \\  "web": {"color": "green"}
    \\}}
;
const test_work_cgroup = "0::/user.slice/user-1000.slice/user@1000.service/sandbox.slice/sandbox-work.slice/sandbox-work-1234-5678.scope\n";
const test_host_cgroup = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/app-foot-1.scope\n";

test "resolve: a sandbox has the values of the configuration and a label" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const info = resolve(arena.allocator(), test_work_cgroup, test_config).?;
    try testing.expectEqualStrings("work", info.name);
    try testing.expectEqual(@as(u32, 0x3a7d44ff), info.color);
    try testing.expectEqualStrings("win-classic-sandbox-work", info.gtk_theme.?);
    try testing.expectEqualStrings("win-classic-sandbox-work-dark", info.gtk_theme_dark.?);
    try testing.expect(!info.host);
    try testing.expect(info.has_label());
}

test "resolve: a sandbox without valid values has the default color" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    // The color is not "#rrggbb".
    const web = resolve(arena.allocator(), "0::/sandbox.slice/sandbox-web.slice/a.scope\n", test_config).?;
    try testing.expectEqual(default_color, web.color);
    // The sandbox is not in the configuration.
    const other = resolve(arena.allocator(), "0::/sandbox.slice/sandbox-other.slice/a.scope\n", test_config).?;
    try testing.expectEqualStrings("other", other.name);
    try testing.expectEqual(default_color, other.color);
    try testing.expectEqual(@as(?[]const u8, null), other.gtk_theme);
    // There is no configuration, or it is not valid.
    const no_config = resolve(arena.allocator(), test_work_cgroup, null).?;
    try testing.expectEqualStrings("work", no_config.name);
    try testing.expectEqual(default_color, no_config.color);
    try testing.expect(no_config.has_label());
    try testing.expectEqual(default_color, resolve(arena.allocator(), test_work_cgroup, "").?.color);
}

test "resolve: a process in no sandbox slice is on the host, without a label" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const info = resolve(arena.allocator(), test_host_cgroup, test_config).?;
    try testing.expectEqualStrings("host", info.name);
    try testing.expectEqual(@as(u32, 0x808080ff), info.color);
    try testing.expect(info.host);
    try testing.expect(!info.has_label());
}

test "resolve: the host without a valid host color has the default color" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    // A configuration that is cut, not valid, or without a host block.
    for ([_][]const u8{ "", "not json", "{\"host\": {}}", "{\"environments\": {}}" }) |json| {
        const info = resolve(arena.allocator(), test_host_cgroup, json).?;
        try testing.expect(info.host);
        try testing.expectEqual(default_color, info.color);
    }
}

test "resolve: without a configuration, a process in no sandbox has no sandbox" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    try testing.expectEqual(@as(?Info, null), resolve(arena.allocator(), test_host_cgroup, null));
    try testing.expectEqual(@as(?Info, null), resolve(arena.allocator(), "", null));
}

test "resolve: only the cgroup gives a sandbox" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    // A cgroup v1 line does not give a sandbox. The process is on the host.
    const info = resolve(arena.allocator(), "1:name=systemd:/sandbox.slice/sandbox-work.slice/a.scope\n0::/app.slice/a.scope\n", test_config).?;
    try testing.expect(info.host);
}

const test_work_info: Info = .{ .name = "work", .color = 0x3a7d44ff };
const test_host_info: Info = .{ .name = "host", .color = 0x808080ff, .host = true };
const test_work_context: Wayland = .{ .context = .{ .engine = engine, .app_id = "work", .instance_id = "work-1234" } };

test "verify: a sandbox needs the security context of the same sandbox" {
    try testing.expect(verify(test_work_info, test_work_context));
    // No security context: for example the Wayland socket of the host.
    try testing.expect(!verify(test_work_info, .none));
    // The compositor does not give the security contexts.
    try testing.expect(!verify(test_work_info, .unknown));
    // An other sandbox, an other engine, or values that are not set.
    try testing.expect(!verify(test_work_info, .{ .context = .{ .engine = engine, .app_id = "web" } }));
    try testing.expect(!verify(test_work_info, .{ .context = .{ .engine = "org.flatpak", .app_id = "work" } }));
    try testing.expect(!verify(test_work_info, .{ .context = .{ .engine = engine } }));
    try testing.expect(!verify(test_work_info, .{ .context = .{ .app_id = "work" } }));
}

test "verify: the host needs no security context" {
    try testing.expect(verify(test_host_info, .none));
    try testing.expect(verify(test_host_info, .unknown));
    try testing.expect(!verify(test_host_info, test_work_context));
    try testing.expect(!verify(test_host_info, .{ .context = .{} }));
    // kwm cannot read the cgroup.
    try testing.expect(verify(null, .none));
    try testing.expect(verify(null, .unknown));
    try testing.expect(!verify(null, test_work_context));
}

fn expect_label(expected: []const u8, info: ?Info, wayland: Wayland) !void {
    var buffer: [128]u8 = undefined;
    var w: Io.Writer = .fixed(&buffer);
    try write_warning_label(&w, info, wayland);
    try testing.expectEqualStrings(expected, w.buffered());
}

test "write_warning_label: the names of the two sources" {
    try expect_label("!!! work", test_work_info, .none);
    try expect_label("!!! work", test_work_info, .unknown);
    try expect_label("!!! work", test_host_info, test_work_context);
    try expect_label("!!! work", null, test_work_context);
    try expect_label("!!! work \u{2260} web", test_work_info, .{ .context = .{ .engine = engine, .app_id = "web" } });
    // The same name from an other engine.
    try expect_label("!!! work", test_work_info, .{ .context = .{ .engine = "org.flatpak", .app_id = "work" } });
    try expect_label("!!! work \u{2260} ?", test_work_info, .{ .context = .{ .engine = engine } });
    try expect_label("!!! ?", test_host_info, .{ .context = .{} });
    // A long app ID, with a byte that is not printable.
    const long = "a\nb" ++ "x" ++ "0123456789" ++ "0123456789" ++ "0123456789" ++ "0123456789";
    try expect_label("!!! a?bx" ++ "0123456789" ++ "0123456789" ++ "01234567...", test_host_info, .{ .context = .{ .app_id = long } });
}

test "write_warning: what each source gives" {
    var buffer: [512]u8 = undefined;
    var w: Io.Writer = .fixed(&buffer);
    try write_warning(&w, test_work_info, .none, 42);
    try testing.expectEqualStrings(
        \\!!! kwm cannot verify the sandbox of this window
        \\
        \\cgroup of process 42: sandbox work
        \\Wayland security context: none
    , w.buffered());

    w = .fixed(&buffer);
    try write_warning(&w, test_host_info, .{ .context = .{ .engine = engine, .app_id = "web" } }, 7);
    try testing.expectEqualStrings(
        \\!!! kwm cannot verify the sandbox of this window
        \\
        \\cgroup of process 7: host, in no sandbox slice
        \\Wayland security context: app ID web, engine mzde.sandboxes, instance (none)
    , w.buffered());

    w = .fixed(&buffer);
    try write_warning(&w, null, .unknown, 0);
    try testing.expect(mem.indexOf(u8, w.buffered(), "cgroup of process 0: unknown, kwm cannot read it\n") != null);
    try testing.expect(mem.indexOf(u8, w.buffered(), "Wayland security context: unknown, the compositor does not give it") != null);
}

test "dim and text_color" {
    try testing.expectEqual(@as(u32, 0x1d3e22ff), dim(0x3a7d44ff));
    try testing.expectEqual(@as(u32, 0xffffffff), text_color(0x3a7d44ff));
    try testing.expectEqual(@as(u32, 0x000000ff), text_color(0xf29718ff));
}

test "gtk_theme_of: the dark theme only when the host prefers dark" {
    try testing.expectEqualStrings("light", gtk_theme_of("light", "dark", false).?);
    try testing.expectEqualStrings("dark", gtk_theme_of("light", "dark", true).?);
    // A sandbox that does not follow the color scheme keeps its theme.
    try testing.expectEqualStrings("light", gtk_theme_of("light", null, true).?);
    try testing.expectEqual(@as(?[]const u8, null), gtk_theme_of(null, null, true));
}


test "resolve: a configuration of more than 100 KB, as read() can hold" {
    var json: std.ArrayList(u8) = .empty;
    defer json.deinit(testing.allocator);
    try json.appendSlice(testing.allocator, "{\"host\": {\"color\": \"#123456\"}, \"environments\": {");
    for (0..60) |i| {
        // Each sandbox has many options that kwm does not read.
        try json.print(testing.allocator, "{s}\"env{}\": {{\"color\": \"#00{x:0>2}80\", \"paths\": [", .{ if (i == 0) "" else ",", i, i });
        for (0..60) |k| try json.print(testing.allocator, "{s}\"~/some/long/path/number/{}\"", .{ if (k == 0) "" else ",", k });
        try json.appendSlice(testing.allocator, "], \"commands\": {\"a\": {\"package\": \"/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-a\"}}}");
    }
    try json.appendSlice(testing.allocator, "}}");
    try testing.expect(json.items.len > 100 * 1024 and json.items.len < config_max);

    var memory: [parse_max]u8 = undefined;
    var fba: std.heap.FixedBufferAllocator = .init(&memory);
    const info = resolve(fba.allocator(), "0::/user.slice/user-1000.slice/user@1000.service/sandbox.slice/sandbox-env59.slice/x.scope\n", json.items).?;
    try testing.expectEqualStrings("env59", info.name);
    try testing.expectEqual(@as(u32, 0x003b80ff), info.color);
}

