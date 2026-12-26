//! GTK 4 in the poll loop of kwm, on the one thread of kwm. The menus of
//! the tray are GTK windows (tray/menu_window.zig). GTK runs on the default
//! main context of GLib; kwm polls the file descriptors of that context
//! with its own poll(), as GLib documents for a loop that is not
//! g_main_loop_run: prepare, query, poll, check, dispatch (refer to
//! g_main_context_prepare(3)). kwm never calls gtk_main or g_main_loop_run,
//! and GTK never runs on a second thread.
//!
//! The check and the dispatch come right after the poll, before kwm
//! handles its own file descriptors (root.zig). From the prepare to the
//! check, the event source of GDK holds a read of the Wayland display of
//! GTK (wl_display_prepare_read, balanced in its check). A call of GTK
//! from a handler of kwm in that span that waits for the display, for
//! example gtk_layer_is_supported, which makes a roundtrip, waits for the
//! other reader to read first (libwayland), and that reader is this same
//! thread: kwm would never move again. After the check, a handler can call
//! GTK.
//!
//! GTK opens a second connection to river (kwm is a client of river twice)
//! and a connection of its own to the session bus, for the settings portal.
//! It starts with the tray, because the menus need the session bus.

const std = @import("std");
const log = std.log.scoped(.gtk);

const glib = @import("glib");
const gobject = @import("gobject");
const gtk = @import("gtk");

/// The most file descriptors of the main context that kwm polls. GTK has a
/// few: the Wayland display, the wake-up of the context, the bus.
pub const max_fds = 32;

var context: ?*glib.MainContext = null;
var fds: [max_fds]glib.PollFD = undefined;
var fd_count: usize = 0;
var max_priority: c_int = 0;
var warned_fds = false;


/// Start GTK once, and take the default main context for this thread.
/// False when GTK cannot start, for example without a display: then kwm
/// has no menus.
pub fn init() bool {
    if (context != null) return true;
    if (gtk.initCheck() == 0) {
        log.err("GTK cannot start: the menus of the tray are not available", .{});
        return false;
    }
    const c = glib.MainContext.default();
    if (c.acquire() == 0) {
        log.err("the main context of GLib is owned by another thread", .{});
        return false;
    }
    context = c;
    log.info("GTK started", .{});
    apply_theme();
    return true;
}


/// The theme of the desktop that kwm follows (FEATURES.md TH1, TH3, TH4)
/// for GTK: the GTK theme, the icon theme and the color scheme, as the
/// GtkSettings of the default display. The menus of kwm then have the theme
/// of mzde, also when kwm runs without the GSettings of the session (the
/// environment of a systemd user service). A value that kwm does not know
/// stays as GTK has it. Refer to TR8.
pub fn apply_theme() void {
    if (context == null) return;
    const settings = gtk.Settings.getDefault() orelse return;
    const object = settings.as(gobject.Object);
    var buffer: [256]u8 = undefined;
    if (@import("theme.zig").gtk_theme_name()) |name| if (std.fmt.bufPrintSentinel(&buffer, "{s}", .{name}, 0)) |z| {
        object.set("gtk-theme-name", z.ptr, @as(?*anyopaque, null));
        log.info("GTK theme: {s}", .{z});
    } else |_| {};
    const icon_theme = @import("icons.zig").app_theme_name();
    if (icon_theme.len > 0) if (std.fmt.bufPrintSentinel(&buffer, "{s}", .{icon_theme}, 0)) |z| {
        object.set("gtk-icon-theme-name", z.ptr, @as(?*anyopaque, null));
    } else |_| {};
    const dark: c_int = @intFromBool(@import("theme.zig").prefer_dark);
    object.set("gtk-application-prefer-dark-theme", dark, @as(?*anyopaque, null));
}


/// True when GTK runs.
pub fn ready() bool {
    return context != null;
}


/// Prepare the main context for poll(): after this call, `poll_fds` gives
/// the file descriptors to poll. Returns the timeout of the context in
/// milliseconds, or null without a timeout. Each call needs a `dispatch`
/// right after the poll, before any code that can call GTK.
pub fn prepare() ?i64 {
    const c = context orelse return null;
    _ = c.prepare(&max_priority);
    var timeout: c_int = -1;
    const n = c.query(max_priority, &timeout, &fds, max_fds);
    if (n > max_fds) {
        // The context has more file descriptors than the buffer: the
        // first ones are polled, and the others wait for the next poll
        // that returns.
        if (!warned_fds) log.warn("the main context of GLib has {} file descriptors, kwm polls {}", .{ n, max_fds });
        warned_fds = true;
        fd_count = max_fds;
    } else {
        fd_count = @intCast(n);
    }
    return if (timeout < 0) null else timeout;
}


/// The file descriptors of the main context, after `prepare`.
pub fn poll_fds() []const glib.PollFD {
    return fds[0..fd_count];
}


/// After the poll: `revents` has the events of the file descriptors of
/// `poll_fds`, in the same order. Check the sources of the context and
/// dispatch the ones that are ready, also the timers.
pub fn dispatch(revents: []const i16) void {
    const c = context orelse return;
    for (fds[0..fd_count], revents) |*fd, r| fd.f_revents = @bitCast(r);
    _ = c.check(max_priority, &fds, @intCast(fd_count));
    c.dispatch();
}
