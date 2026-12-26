//! The end of a forked copy of kwm (CF7).
//!
//! kwm has threads (GTK, the driver of the GPU). In a forked copy, only the
//! thread that calls fork continues, and a lock that an other thread holds
//! stays locked. Thus the copy uses no function that can take a lock (not
//! the log of kwm), and it exits with `_exit`. The exit handlers of kwm and
//! of its libraries (atexit) must not run in the copy: the handlers of the
//! NVIDIA driver stop or crash there, and a copy that does not exit keeps
//! the connection of kwm to river (2026-12-26).

const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;

const posix = @import("posix");


/// Exits the copy with `status`. The exit handlers do not run.
pub fn leave(status: u8) noreturn {
    posix._exit(status);
}


/// Writes "kwm: <what> failed: <error>" to stderr, then exits the copy with
/// `status`.
pub fn fail(what: []const u8, err: anyerror, status: u8) noreturn {
    var buffer: [256]u8 = undefined;
    const line = std.fmt.bufPrint(
        &buffer,
        "kwm: {s} failed: {s}\n",
        .{ what, @errorName(err) },
    ) catch "kwm: a forked copy failed\n";
    _ = linux.write(2, line.ptr, line.len);
    leave(status);
}


const testing = struct {
    extern "c" fn atexit(handler: *const fn () callconv(.c) void) c_int;

    var parent: linux.pid_t = 0;
    var pipe_write: i32 = -1;

    // Writes one byte to the pipe when it runs in a process other than the
    // test, that is, in a forked copy.
    fn handler() callconv(.c) void {
        if (linux.getpid() != parent) _ = linux.write(pipe_write, "x", 1);
    }

    // Forks a copy that exits with `exit_fn`, and returns the number of
    // bytes that the exit handlers of the copy wrote.
    fn handler_bytes(comptime exit_fn: fn (u8) noreturn) !usize {
        var fds: [2]i32 = undefined;
        try std.testing.expectEqual(.SUCCESS, linux.errno(linux.pipe2(&fds, .{ .CLOEXEC = true })));
        defer posix.close(fds[0]);
        pipe_write = fds[1];

        const pid = try posix.fork();
        if (pid == 0) exit_fn(0);
        posix.close(fds[1]);
        pipe_write = -1;
        _ = try posix.waitpid(pid, 0);

        var buffer: [8]u8 = undefined;
        const rc = linux.read(fds[0], &buffer, buffer.len);
        try std.testing.expectEqual(.SUCCESS, linux.errno(rc));
        return rc;
    }
};

test "leave: the exit handlers do not run in a forked copy" {
    if (!builtin.link_libc) return error.SkipZigTest;

    testing.parent = linux.getpid();
    try std.testing.expectEqual(0, testing.atexit(&testing.handler));

    // The test sees the handlers: `exit` runs them in the copy.
    try std.testing.expectEqual(1, try testing.handler_bytes(posix.exit));
    try std.testing.expectEqual(0, try testing.handler_bytes(leave));
}
