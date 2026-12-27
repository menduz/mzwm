//! The menus of kwm (FEATURES.md TR8): the menu of a tray item
//! (com.canonical.dbusmenu), and the rows that kwm gives (`choose`, for
//! example the actions of a notification). There is one menu at a time.
//!
//! kwm has no toolkit. It starts kwm-menu (src/menu-helper/kwm-menu.c, next
//! to the executable of kwm) for each menu: a GTK 3 program that shows a
//! GtkMenu of the GTK theme of kwm, as waybar and the panel of Xfce do. For
//! a tray item, libdbusmenu-gtk3 in kwm-menu reads the dbusmenu of the item
//! and sends the events of the menu to it. For `choose`, the exit status of
//! kwm-menu tells the chosen row. kwm stops kwm-menu (SIGTERM) to close the
//! menu, and forgets the menu when kwm-menu exits (`child_exited`, from
//! SIGCHLD).

const std = @import("std");
const mem = std.mem;
const log = std.log.scoped(.tray_menu);

const posix = @import("posix");
const sd = @import("../sd_bus.zig");
const Context = @import("../context.zig");
const forked = @import("../forked.zig");
const theme = @import("../theme.zig");
const icons = @import("../icons.zig");

const ctx = Context.get();

const menu_interface = "com.canonical.dbusmenu";

/// The most rows of a menu of `choose` (kwm-menu.c, max_rows).
const max_rows = 200;

/// Where the menu shows: the position of the icon in logical pixels of its
/// output. `x` is the left edge of the icon, `y` is the edge of the bar
/// below a top bar or above a bottom bar, and `right` is the distance from
/// the right edge of the icon to the right edge of the output. The menu
/// starts at the left edge of the icon, or ends at its right edge when the
/// icon is nearer to the right edge of the output.
pub const Place = struct {
    x: i32,
    y: i32,
    right: i32,
    /// For a bottom bar: the distance from the bottom edge of the output to
    /// `y`. The menu then ends at `y`. null: the menu starts at `y`.
    bottom: ?i32 = null,
};

/// A menu of rows that kwm gives (`choose`), not of a tray item: the
/// callback gets the index of the chosen row, or null.
pub const Choice = struct {
    callback: *const fn (cookie: u32, row: ?usize) void,
    cookie: u32,
};

const Menu = struct {
    /// The bus of the tray item. null for a menu of `choose`.
    bus: ?*sd.Bus,
    /// A menu of `choose`, not of a tray item.
    choice: ?Choice = null,
    /// The bus name of the tray item, and the path of its menu.
    service: [:0]const u8 = "",
    path: [:0]const u8 = "",
    /// The process of kwm-menu that shows the menu.
    helper: posix.pid_t,
};

var menu: ?Menu = null;
/// The number of menus that opened. Refer to `opened`.
var open_count: u32 = 0;


/// Show the menu at `path` of the item at `service`.
pub fn open(bus: *sd.Bus, service: []const u8, path: []const u8, place: Place) void {
    close();
    open_count +%= 1;
    var arena: std.heap.ArenaAllocator = .init(ctx.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const args = [_][]const u8{ "dbusmenu", service, path };
    const pid = start_helper(a, place, &args) orelse return;
    const service_z = ctx.gpa.dupeSentinel(u8, service, 0) catch return stop(pid);
    const path_z = ctx.gpa.dupeSentinel(u8, path, 0) catch {
        ctx.gpa.free(service_z);
        return stop(pid);
    };
    menu = .{ .bus = bus, .service = service_z, .path = path_z, .helper = pid };
    log.info("{s}: the menu shows: kwm-menu {}", .{ service, pid });
}


/// Show `rows` in a menu with the title `title`. The callback of `choice`
/// gets the index of the chosen row, or null without a choice.
pub fn choose(title: []const u8, rows: []const []const u8, place: Place, choice: Choice) void {
    close();
    open_count +%= 1;
    if (rows.len == 0) return choice.callback(choice.cookie, null);
    var arena: std.heap.ArenaAllocator = .init(ctx.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const n = @min(rows.len, max_rows);
    const args = a.alloc([]const u8, 2 + n) catch return choice.callback(choice.cookie, null);
    args[0] = "rows";
    args[1] = title;
    @memcpy(args[2..], rows[0..n]);
    const pid = start_helper(a, place, args) orelse return choice.callback(choice.cookie, null);
    menu = .{ .bus = null, .choice = choice, .helper = pid };
    log.info("the menu {s} shows: {} rows", .{ title, n });
}


/// A value that changes each time that a menu opens. Compare the values
/// before and after a click to know if the click opened a menu.
pub fn opened() u32 {
    return open_count;
}


/// True when the menu of the item at `service` shows.
pub fn is_open(service: []const u8) bool {
    const m = menu orelse return false;
    return m.bus != null and mem.eql(u8, m.service, service);
}


/// Close the menu without a choice. kwm does this when the user clicks a
/// different window or the bar, focuses a different window, or goes to a
/// different output. kwm-menu stops without the event "closed" of
/// libdbusmenu: kwm sends it to the item.
pub fn dismiss() void {
    const m = menu orelse return;
    log.debug("{s}: dismiss the menu", .{ m.service });
    if (m.bus) |bus| send_event(bus, m.service, m.path, "closed");
    close();
    if (m.choice) |c| c.callback(c.cookie, null);
}


/// Stop kwm-menu and forget the menu.
pub fn close() void {
    const m = menu orelse return;
    stop(m.helper);
    forget();
}


/// The process `pid` exited (SIGCHLD) with the wait status `status`. When it
/// is kwm-menu, its menu closed. libdbusmenu sent the events of the entries
/// and of the submenus to the item, not the event "closed" of the menu: kwm
/// sends it. The exit status tells the row of a menu of `choose`.
pub fn child_exited(pid: posix.pid_t, status: u32) void {
    const m = menu orelse return;
    if (m.helper != pid) return;
    log.debug("kwm-menu {} exited, status {}", .{ pid, status });
    if (m.bus) |bus| send_event(bus, m.service, m.path, "closed");
    forget();
    const c = m.choice orelse return;
    const exited = posix.W.IFEXITED(status);
    const code = posix.W.EXITSTATUS(status);
    c.callback(c.cookie, if (exited and code >= 1 and code <= max_rows) code - 1 else null);
}


fn forget() void {
    const m = menu orelse return;
    menu = null;
    if (m.bus != null) {
        ctx.gpa.free(m.service);
        ctx.gpa.free(m.path);
    }
    log.info("the menu closed", .{});
}


fn stop(pid: posix.pid_t) void {
    _ = std.c.kill(pid, .TERM);
}


fn send_event(bus: *sd.Bus, service: [:0]const u8, path: [:0]const u8, event: [:0]const u8) void {
    _ = sd.sd_bus_call_method_async(
        bus, null, service, path, menu_interface, "Event",
        null, null, "isvu", @as(c_int, 0), event.ptr, "i", @as(c_int, 0), @as(u32, 0),
    );
}


/// The path of kwm-menu: next to the executable of kwm. null: no kwm-menu.
fn helper_path(buffer: []u8) ?[:0]const u8 {
    var exe: [std.fs.max_path_bytes]u8 = undefined;
    const n = std.c.readlink("/proc/self/exe", &exe, exe.len);
    if (n <= 0) return null;
    const dir = std.fs.path.dirname(exe[0..@intCast(n)]) orelse return null;
    const path = std.fmt.bufPrintSentinel(buffer, "{s}/kwm-menu", .{dir}, 0) catch return null;
    if (std.c.access(path.ptr, std.c.X_OK) != 0) return null;
    return path;
}


/// Start kwm-menu at `place` with the arguments of the menu `menu_args`
/// (kwm-menu.c, "Usage"). null when it cannot start.
fn start_helper(a: mem.Allocator, place: Place, menu_args: []const []const u8) ?posix.pid_t {
    var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = helper_path(&path_buffer) orelse {
        log.err("no kwm-menu next to kwm: no menus", .{});
        return null;
    };
    const right: i32 = if (place.right < place.x) place.right else -1;
    const place_args = [_][]const u8{
        std.fmt.allocPrint(a, "{}", .{place.x}) catch return null,
        std.fmt.allocPrint(a, "{}", .{place.y}) catch return null,
        std.fmt.allocPrint(a, "{}", .{right}) catch return null,
        std.fmt.allocPrint(a, "{}", .{place.bottom orelse -1}) catch return null,
        theme.gtk_theme_name() orelse "",
        icons.app_theme_name(),
        if (theme.prefer_dark) "1" else "0",
    };
    const argv = a.allocSentinel(?[*:0]const u8, 1 + place_args.len + menu_args.len, null) catch return null;
    argv[0] = path.ptr;
    for (place_args, 0..) |arg, i| argv[1 + i] = (a.dupeSentinel(u8, arg, 0) catch return null).ptr;
    for (menu_args, 0..) |arg, i| argv[1 + place_args.len + i] = (a.dupeSentinel(u8, arg, 0) catch return null).ptr;
    const env_block = ctx.env.createPosixBlock(a, .{}) catch return null;

    const pid = posix.fork() catch |err| {
        log.err("fork for kwm-menu failed: {}", .{err});
        return null;
    };
    if (pid == 0) {
        _ = posix.setsid() catch {};
        _ = posix.system.sigprocmask(posix.SIG.SETMASK, &posix.sigemptyset(), null);
        const err = posix.execveZ(path.ptr, argv.ptr, env_block.slice.ptr);
        forked.fail("execve kwm-menu", err, 127);
    }
    return pid;
}
