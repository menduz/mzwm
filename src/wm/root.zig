const build_options = @import("build_options");
const std = @import("std");
const Io = std.Io;
const log = std.log.scoped(.kwm);

const wayland = @import("wayland");
const wl = wayland.client.wl;

const posix = @import("posix");

const utils = @import("utils.zig");
const types = @import("types.zig");
const binding = @import("binding.zig");
const Window = @import("window.zig");
const Context = @import("context.zig");
const widgets = @import("widgets.zig");
const tray = @import("tray.zig");
// GTK comes with the tray: without it, the build has no GTK modules.
const gtk = if (build_options.tray_enabled) @import("gtk.zig") else struct {
    pub const max_fds = 0;
};
const poll_timeout = @import("lib").poll_timeout;

const FDType = enum {
    wayland,
    signal,
    bar_status,
    key_repeat,
    widget_script,
    tray,
    /// A file descriptor of the main context of GLib (GTK, the menus of
    /// the tray). Refer to gtk.zig.
    glib,
    overlay,
    sandbox_ps,
};

pub const Layout = @import("layout.zig");
pub const BarArea = types.BarArea;
pub const WindowAttachMode = types.WindowAttachMode;
pub const BindingAction = binding.Action;
pub const XkbBindingEvent = binding.XkbBinding.Event;
pub const PointerBindingEvent = binding.PointerBinding.Event;
pub const WindowDecoration = Window.Decoration;
pub const RiverInputs = types.RiverInputs;
pub const Button = types.Button;
pub const bindings_list = @import("bindings_list.zig");
pub const palette = @import("lib").theme.palette;


const ctx = Context.get();
pub const init = Context.init;
pub const deinit = Context.deinit;


pub fn run(wl_display: *wl.Display) !void {
    Context.check_init();

    const wayland_fd = wl_display.getFd();

    var mask = posix.sigemptyset();
    posix.sigaddset(&mask, posix.SIG.INT);
    posix.sigaddset(&mask, posix.SIG.TERM);
    posix.sigaddset(&mask, posix.SIG.QUIT);
    posix.sigaddset(&mask, posix.SIG.CHLD);
    posix.sigprocmask(posix.SIG.BLOCK, &mask, null);
    const signal_fd = try posix.signalfd(-1, &mask, (1 << @bitOffsetOf(posix.O, "NONBLOCK")) | (1 << @bitOffsetOf(posix.O, "CLOEXEC")));
    defer posix.close(signal_fd);

    // One more file descriptor for each widget script, and the file
    // descriptors of the main context of GLib.
    const fd_type_num = @typeInfo(FDType).@"enum".field_names.len + 2 * widgets.max_widgets + gtk.max_fds;
    var fd_buffer: [fd_type_num]posix.pollfd = undefined;
    var fd_type_buffer: [fd_type_num]FDType = undefined;
    var poll_fds: std.ArrayList(posix.pollfd) = .initBuffer(&fd_buffer);
    var fd_types: std.ArrayList(FDType) = .initBuffer(&fd_type_buffer);

    log.info("start running", .{});
    defer log.info("stop running", .{});

    while (ctx.running) {
        defer poll_fds.clearRetainingCapacity();
        defer fd_types.clearRetainingCapacity();

        try poll_fds.appendBounded(.{ .fd = wayland_fd, .events = posix.POLL.IN, .revents = 0 });
        try fd_types.appendBounded(.wayland);

        try poll_fds.appendBounded(.{ .fd = signal_fd, .events = posix.POLL.IN, .revents = 0 });
        try fd_types.appendBounded(.signal);

        if (ctx.bar_status_fd) |fd| {
            try poll_fds.appendBounded(.{ .fd = fd, .events = posix.POLL.IN, .revents = 0 });
            try fd_types.appendBounded(.bar_status);
        }

        if (ctx.key_repeat) |key_repeat| {
            if (key_repeat.is_repeating()) {
                try poll_fds.appendBounded(.{ .fd = key_repeat.timer_fd, .events = posix.POLL.IN, .revents = 0 });
                try fd_types.appendBounded(.key_repeat);
            }
        }

        if (comptime build_options.bar_enabled) {
            var script_fd_buffer: [2 * widgets.max_widgets]posix.fd_t = undefined;
            for (widgets.script_fds(&script_fd_buffer)) |fd| {
                try poll_fds.appendBounded(.{ .fd = fd, .events = posix.POLL.IN, .revents = 0 });
                try fd_types.appendBounded(.widget_script);
            }
        }

        ctx.run_timer_tasks();

        // The session bus of the tray. A timeout of sd-bus that is due, for
        // example of a call without reply, runs now.
        var tray_timeout: ?i64 = null;
        if (comptime build_options.tray_enabled) {
            tray_timeout = tray.timeout();
            if (tray_timeout == 0) {
                tray.dispatch();
                tray_timeout = tray.timeout();
            }
            if (tray.poll_fd()) |fd| {
                try poll_fds.appendBounded(fd);
                try fd_types.appendBounded(.tray);
            }
            // The main context of GLib: prepare and query before the
            // poll, check and dispatch after it (gtk.zig). Its timeout
            // caps the timeout of the poll.
            tray_timeout = poll_timeout.min(tray_timeout, gtk.prepare());
            for (gtk.poll_fds()) |fd| {
                try poll_fds.appendBounded(.{ .fd = fd.f_fd, .events = @bitCast(fd.f_events), .revents = 0 });
                try fd_types.appendBounded(.glib);
            }
        }

        if (comptime build_options.bar_enabled) {
            if (@import("tooltip.zig").ps_poll_fd()) |fd| {
                try poll_fds.appendBounded(fd);
                try fd_types.appendBounded(.sandbox_ps);
            }
        }

        if (comptime build_options.overlay_enabled) {
            if (@import("overlay.zig").poll_fd()) |fd| {
                try poll_fds.appendBounded(fd);
                try fd_types.appendBounded(.overlay);
            }
        }

        _ = wl_display.flush();

        const timeout = poll_timeout.get(
            if (ctx.timer_tasks.peek()) |*task| task.time.toMilliseconds() else null,
            Io.Timestamp.now(ctx.io, .awake).toMilliseconds(),
            tray_timeout,
        );
        log.debug("poll timeout: {}", .{ timeout });
        _ = try posix.poll(poll_fds.items, @intCast(timeout));

        // The sources of GLib that are ready, and its timers: each prepare
        // above gets this check and dispatch, also when no file descriptor
        // of GLib has an event. Before the handlers of the other file
        // descriptors: from the prepare to the check, the event source of
        // GDK holds a read of the Wayland display of GTK
        // (wl_display_prepare_read), and a handler below that calls GTK
        // can wait for that display (gtk_layer_is_supported makes a
        // roundtrip): it would wait for the read of GDK for ever, on the
        // one thread of kwm. Refer to gtk.zig.
        if (comptime build_options.tray_enabled) {
            var revents_buffer: [gtk.max_fds]i16 = undefined;
            var count: usize = 0;
            for (fd_types.items, poll_fds.items) |fd_type, poll_fd| {
                if (fd_type != .glib) continue;
                revents_buffer[count] = poll_fd.revents;
                count += 1;
            }
            gtk.dispatch(revents_buffer[0..count]);
        }

        for (fd_types.items, poll_fds.items) |fd_type, poll_fd| {
            // A script that stops gives POLL.HUP. Read to the end of the pipe.
            // sd-bus reads and writes the bus, and finds the errors.
            const events: i16 = switch (fd_type) {
                .widget_script, .overlay, .sandbox_ps => posix.POLL.IN | posix.POLL.HUP,
                .tray => poll_fd.events | posix.POLL.HUP | posix.POLL.ERR,
                // GLib gets all its events below.
                .glib => 0,
                else => posix.POLL.IN,
            };
            if (poll_fd.revents & events != 0) {
                switch (fd_type) {
                    .wayland => if (wl_display.dispatch() != .SUCCESS) return error.DispatchFailed,
                    .signal => {
                        const signal_info = try read(posix.siginfo_t, poll_fd.fd) orelse continue;
                        ctx.handle_signal(signal_info.signo);
                    },
                    .bar_status => ctx.update_bar_status(),
                    .key_repeat => {
                        const count = try read(u64, poll_fd.fd) orelse continue;
                        ctx.key_repeat.?.repeat(count);
                    },
                    .widget_script => if (comptime build_options.bar_enabled) widgets.handle_script_fd(poll_fd.fd),
                    .tray => if (comptime build_options.tray_enabled) tray.dispatch(),
                    .glib => {},
                    .overlay => if (comptime build_options.overlay_enabled) @import("overlay.zig").handle_fd(),
                    .sandbox_ps => if (comptime build_options.bar_enabled) @import("tooltip.zig").handle_ps_fd(),
                }
            }
        }
    }
}


fn read(comptime T: type, fd: posix.fd_t) !?T {
    var data: T = undefined;
    const buffer: *[@sizeOf(T)]u8 = @ptrCast(&data);
    const nbytes = posix.read(fd, buffer) catch |err| {
        switch (err) {
            error.WouldBlock => return null,
            else => return err,
        }
    };
    if (nbytes != @sizeOf(T)) return null;
    return data;
}


test {
    // The tests of the files of wm with tests. The files of lib have their
    // own test binary (src/lib/root.zig).
    _ = @import("bar_colors.zig");
    _ = @import("bindings_list.zig");
    _ = @import("forked.zig");
    if (comptime build_options.overlay_enabled) _ = @import("vt.zig");
    _ = @import("icons.zig");
    _ = @import("sandbox.zig");
    _ = @import("sandbox_info.zig");
    _ = @import("widgets/common.zig");
    _ = @import("widgets/cpu.zig");
}
