//! The notifications of kwm, in the place of dunst. Refer to doc/dunst.md.
//!
//! - notify/queue.zig: the lists waiting, displayed and history.
//! - notify/bus.zig: org.freedesktop.Notifications and the control methods
//!   on the session bus, on the connection of the tray.
//! - notify/view.zig: a layer surface for each displayed notification.
//! - This file: the clock, the timer, the signals, the sound, and the action
//!   of a notification.
//!
//! After each change of the lists, `changed` updates the lists (dunst
//! queues_update), sends the signals, plays the sounds, sets the timer of
//! the next change and draws the notifications in the next render sequence.

const std = @import("std");
const mem = std.mem;
const log = std.log.scoped(.notify);

const build_options = @import("build_options");

const Context = @import("context.zig");
const queue_zig = @import("lib").notify.queue;
const bus = @import("notify/bus.zig");
const view = @import("notify/view.zig");
const present = @import("lib").present;

pub const Queue = queue_zig.Queue;
pub const Notification = queue_zig.Notification;

const ctx = Context.get();

var queue_storage: ?Queue = null;
/// The screen is locked: no notification shows (doc/dunst.md, 4.6).
var locked = false;
/// The user paused the notifications.
var paused_by_user = false;
/// The time of the pending timer, or null.
var timer_at: ?i64 = null;


pub fn queue() *Queue {
    if (queue_storage == null) queue_storage = .init(ctx.gpa);
    return &queue_storage.?;
}


pub fn deinit() void {
    view.deinit();
    if (queue_storage) |*q| q.deinit();
    queue_storage = null;
    timer_at = null;
}


/// The monotonic clock, in milliseconds.
pub fn now() i64 {
    return std.Io.Timestamp.now(ctx.io, .awake).toMilliseconds();
}


/// The wall clock, in seconds since 1970.
pub fn wall() i64 {
    return @divFloor(std.Io.Timestamp.now(ctx.io, .real).toMilliseconds(), 1000);
}


/// The lists changed: update them, send the signals, play the sounds, and
/// draw.
pub fn changed() void {
    const q = queue();
    const t = now();
    q.update(t);

    var closed = q.take_closed();
    defer {
        for (closed.items) |c| q.gpa.free(c.sender);
        closed.deinit(q.gpa);
    }
    for (closed.items) |c| bus.notification_closed(c.id, @intFromEnum(c.reason), c.sender);

    for (q.sounds.items) |id| play_sound(id);
    q.sounds.clearRetainingCapacity();

    if (q.dirty) {
        q.dirty = false;
        bus.counts_changed();
        view.request_render();
    }
    schedule(t);
}


/// The view changed the speed of a timeout: set the timer again.
pub fn reschedule() void {
    schedule(now());
}


fn schedule(t: i64) void {
    const at = queue().next_change(t) orelse return;
    // A timer that comes before is enough: it schedules the next one.
    if (timer_at) |pending| if (pending <= at and pending >= t) return;
    timer_at = at;
    ctx.run_later(.fromMilliseconds(@max(0, at - t)), on_timer);
}


fn on_timer(_: *Context) void {
    const at = timer_at orelse return;
    if (now() < at) return;
    timer_at = null;
    // The age text changes once a second: draw again.
    view.request_render();
    changed();
}


/// The screen is locked or unlocked.
pub fn set_locked(value: bool) void {
    locked = value;
    queue().set_paused(locked or paused_by_user);
    changed();
}


/// The user pauses or resumes the notifications.
pub fn set_paused(value: bool) void {
    paused_by_user = value;
    queue().set_paused(locked or paused_by_user);
    changed();
}


pub fn paused() bool {
    return paused_by_user;
}


fn play_sound(id: u32) void {
    const player = build_options.notify_sound_player;
    const file = build_options.notify_sound_file;
    if (player.len == 0 or file.len == 0) return;
    log.info("sound of notification {}", .{ id });
    ctx.spawn(&.{ player, file });
}


/// The action of the notification `id`: a click on it, or the control
/// method Action. Returns false when it has no action and no URL.
pub fn do_action(id: u32) bool {
    const n = queue().find(id) orelse return false;
    return do_choice(n, queue_zig.choice(n));
}


/// Do `choice` for `n`. Returns false for `.none`.
pub fn do_choice(n: *Notification, choice: queue_zig.Choice) bool {
    switch (choice) {
        .none => return false,
        .invoke => |key| invoke(n, key),
        .open => |url| open_url(n, url),
        .menu => view.open_menu(n),
    }
    return true;
}


/// The button of the action `index` of the notification `id` was clicked.
pub fn button_chosen(id: u32, index: usize) void {
    const n = queue().find(id) orelse return;
    if (index < n.actions.len) invoke(n, n.actions[index].key);
}


/// The row `row` of the menu of the notification `id` was chosen.
pub fn menu_chosen(id: u32, row: usize) void {
    const n = queue().find(id) orelse return;
    const r = queue_zig.menu_row(n, row) orelse return;
    switch (r) {
        .action => |action| invoke(n, action.key),
        .url => |url| open_url(n, url.url),
    }
}


fn invoke(n: *Notification, key: []const u8) void {
    if (!n.valid) return;
    log.debug("notification {}: action {s}", .{ n.id, key });
    bus.action_invoked(n.id, key, n.sender);
    focus_client(n);
}


/// After an action, the window of the client gets the focus: river ignores
/// xdg-activation of windows (doc/dunst.md, F-3.12). The window with the app
/// ID of the desktop-entry hint, else the newest window of the process.
fn focus_client(n: *const Notification) void {
    var app_id: ?[]const u8 = null;
    if (n.desktop_entry.len > 0 and ctx.window_with_app_id(n.desktop_entry) != null) {
        app_id = n.desktop_entry;
    } else if (n.pid > 0) {
        var it = ctx.focus_stack.safeIterator(.forward);
        while (it.next()) |window| {
            if (window.pid == n.pid) {
                app_id = window.app_id;
                break;
            }
        }
    }
    const id = app_id orelse return;
    present.request.set(id) catch return;
    ctx.manage_dirty(@src());
}


/// Open `url` with xdg-open. The URL of a notification of a sandbox opens
/// in that sandbox (doc/dunst.md, section 11).
fn open_url(n: *const Notification, url: []const u8) void {
    log.debug("notification {}: open {s}", .{ n.id, url });
    var buffer: [4096]u8 = undefined;
    if (n.sandbox) |s| {
        const program = find_program(&buffer, "sandbox") orelse return log.warn("open {s}: no sandbox in PATH", .{ url });
        ctx.spawn(&.{ program, "run", s.name, "--", "xdg-open", url });
    } else {
        const program = find_program(&buffer, "xdg-open") orelse return log.warn("open {s}: no xdg-open in PATH", .{ url });
        ctx.spawn(&.{ program, url });
    }
}


/// The path of the program `name` in the PATH of kwm. ctx.spawn needs a
/// path: execve does not search PATH.
fn find_program(buffer: []u8, name: []const u8) ?[]const u8 {
    const path = ctx.env.get("PATH") orelse return null;
    var dirs = mem.tokenizeScalar(u8, path, ':');
    while (dirs.next()) |dir| {
        const candidate = std.fmt.bufPrintSentinel(buffer, "{s}/{s}", .{ dir, name }, 0) catch continue;
        if (std.c.access(candidate.ptr, std.c.X_OK) == 0) return candidate;
    }
    return null;
}
