//! The sandbox of a process, read from /proc: the part of lib/sandbox.zig
//! with system calls. `read` gives the sandbox of the client of a window
//! (`Info`); the rules, the verification and the colors are in
//! lib/sandbox.zig, and this file exports them again, so the files of wm
//! import only this one.

const std = @import("std");
const fmt = std.fmt;

const posix = @import("posix");

const rules = @import("lib").sandbox;

pub const Info = rules.Info;
pub const SecurityContext = rules.SecurityContext;
pub const Wayland = rules.Wayland;
pub const config_path = rules.config_path;
pub const default_color = rules.default_color;
pub const host_name = rules.host_name;
pub const host_tooltip = rules.host_tooltip;
pub const warning_color = rules.warning_color;
pub const engine = rules.engine;
pub const buffer_size = rules.buffer_size;
pub const resolve = rules.resolve;
pub const verify = rules.verify;
pub const write_warning_label = rules.write_warning_label;
pub const write_warning = rules.write_warning;
pub const parse_cgroup = rules.parse_cgroup;
pub const gtk_theme_of = rules.gtk_theme_of;
pub const parse_config = rules.parse_config;
pub const parse_color = rules.parse_color;
pub const dim = rules.dim;
pub const name_color = rules.name_color;
pub const text_color = rules.text_color;

const cgroup_max = rules.cgroup_max;
const config_max = rules.config_max;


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
