//! The activity of the windows (FEATURES.md AC): the facts of
//! river_window_activity_v1 (the river fork), the activation tokens of kwm,
//! the locks of the Inhibit portal, and the timer of the spinner and of the
//! blink. lib/activity.zig has the rules; this file applies them.
//!
//! - activation_requested: a token of kwm presents the window, another one
//!   makes a window without the focus want attention (AC3, AC4).
//! - idle_inhibit and the locks of InhibitStart/InhibitEnd make a window
//!   busy (AC6); a lock names the window of an exported handle, that river
//!   gives with exported_window.
//! - The timer runs while a window is busy or has activity: it redraws the
//!   title bars and the bars for the spinner (AC8) and the blink (AC9).

const std = @import("std");
const Io = std.Io;
const mem = std.mem;
const log = std.log.scoped(.activity);

const wayland = @import("wayland");
const river = wayland.client.river;
const xdg = wayland.client.xdg;

const activity = @import("lib").activity;
const build_options = @import("build_options");

const Context = @import("context.zig");
const Window = @import("window.zig");

const ctx = Context.get();

/// The activation tokens that kwm made (AC2).
var tokens: activity.Tokens(16) = .{};

/// The timer of the spinner and of the blink runs.
var ticking = false;


pub fn now_ms() u64 {
    return @intCast(@max(0, Io.Timestamp.now(ctx.io, .awake).toMilliseconds()));
}

/// The bright ball of the spinners now (AC8).
pub fn spinner_frame() usize {
    return activity.spinner_frame(now_ms());
}

/// The phase of the blink now (AC9).
pub fn blink_on() bool {
    return activity.blink_on(now_ms());
}


/// Apply `event` to the activity of `window` (lib/activity.zig step).
pub fn event(window: *Window, e: activity.Event) void {
    const before = window.activity;
    const focused = ctx.focused_window() == window;
    window.activity = activity.step(before, e, focused);
    const after = window.activity;
    if (activity.busy(before) == activity.busy(after) and before.activity == after.activity) return;
    log.debug("<{*}> busy: {}, activity: {} ({s})", .{ window, activity.busy(after), after.activity, @tagName(e) });
    redraw(true);
    if (activity.busy(after) or after.activity) start();
}


/// True when a window is busy or has activity.
fn any() bool {
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |window| {
        if (activity.busy(window.activity) or window.activity.activity) return true;
    }
    return false;
}

/// True when a window that shows is busy, or has activity and the phase of
/// the blink changed (`blink_changed`): its title bar or its tab changes.
fn any_shown(blink_changed: bool) bool {
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |window| {
        if (!(activity.busy(window.activity) or (blink_changed and window.activity.activity))) continue;
        if (window.is_visible()) return true;
        if (window.host) |host| if (host.active_window()) |active| if (active.is_visible()) return true;
    }
    return false;
}

/// True when the busy state or the activity of `window`, or of a tab of
/// its host window, changes its look with the timer.
fn changes(window: *Window) bool {
    const host = window.host orelse return activity.busy(window.activity) or window.activity.activity;
    const list = host.all_windows(ctx.gpa) catch return true;
    defer ctx.gpa.free(list);
    for (list) |w| if (activity.busy(w.activity) or w.activity.activity) return true;
    return false;
}

/// The phase of the blink at the last redraw of the tags.
var last_blink = true;

/// The title bars draw again in the next manage sequence, and the bars
/// now. `all`: everything, after a change; else only what the timer
/// changes: the title bars of the windows that show, the tags at a change
/// of the phase of the blink, the title area of a bar whose window changes.
fn redraw(all: bool) void {
    const blink = blink_on();
    const blink_changed = blink != last_blink;
    last_blink = blink;
    if (all or any_shown(blink_changed)) ctx.manage_dirty(@src());
    if (comptime build_options.bar_enabled) {
        const tags = all or blink_changed;
        var it = ctx.outputs.safeIterator(.forward);
        while (it.next()) |output| {
            if (tags) output.bar.damage(.tags);
            const shown = ctx.bar_window_in(output);
            if (all or (shown != null and changes(shown.?))) output.bar.damage(.title);
        }
    }
}

fn start() void {
    if (ticking) return;
    ticking = true;
    ctx.run_later(.fromMilliseconds(@intCast(activity.spinner_ms)), tick);
}

fn tick(_: *Context) void {
    if (!any()) {
        ticking = false;
        redraw(true);
        return;
    }
    redraw(false);
    ctx.run_later(.fromMilliseconds(@intCast(activity.spinner_ms)), tick);
}


// The activation tokens -----------------------------------------------------

/// What kwm does with a token when river gives it: the notification server
/// sends ActivationToken and ActionInvoked (AC2).
pub const TokenHandler = *const fn (data: *anyopaque, token: ?[]const u8) void;

const Pending = struct {
    object: *xdg.ActivationTokenV1,
    handler: TokenHandler,
    data: *anyopaque,
};

/// Ask river for an activation token; `handler` gets it with `data`, or
/// null without xdg-activation-v1.
pub fn request_token(handler: TokenHandler, data: *anyopaque) void {
    const activation = ctx.xdg_activation orelse return handler(data, null);
    const object = activation.getActivationToken() catch return handler(data, null);
    const pending = ctx.gpa.create(Pending) catch {
        object.destroy();
        return handler(data, null);
    };
    pending.* = .{ .object = object, .handler = handler, .data = data };
    object.setListener(*Pending, token_listener, pending);
    object.commit();
}

fn token_listener(object: *xdg.ActivationTokenV1, e: xdg.ActivationTokenV1.Event, pending: *Pending) void {
    switch (e) {
        .done => |data| {
            const token = mem.span(data.token);
            tokens.add(token, now_ms());
            log.debug("activation token {s}", .{token});
            pending.handler(pending.data, token);
            object.destroy();
            ctx.gpa.destroy(pending);
        },
    }
}

/// True when kwm made `token` and did not spend it yet: Tokens.take spends
/// it. A notification checks its token after a while: an unspent token
/// means that the client activated no window (activity.zig of notify).
pub fn take_token(token: []const u8) bool {
    return tokens.take(token, now_ms());
}


// The events of river_window_activity_v1 ------------------------------------

pub fn listener(_: *river.WindowActivityV1, e: river.WindowActivityV1.Event, _: *Context) void {
    switch (e) {
        .activation_requested => |data| {
            const window = window_of(data.window) orelse return;
            const token = mem.span(data.token);
            const own = tokens.take(token, now_ms());
            const request = activity.on_activation(own, ctx.focused_window() == window);
            log.debug("<{*}> activation requested (token of kwm: {}): {s}", .{ window, own, @tagName(request) });
            switch (request) {
                .present => ctx.present_activated(window),
                .attention => event(window, .attention),
                .none => {},
            }
        },
        .idle_inhibit => |data| {
            const window = window_of(data.window) orelse return;
            event(window, .{ .idle = data.inhibited != 0 });
        },
        .exported_window => |data| {
            const handle = mem.span(data.handle);
            const window = if (data.window) |w| window_of(w) else null;
            resolve_locks(handle, window);
        },
    }
}

fn window_of(object: ?*river.WindowV1) ?*Window {
    const o = object orelse return null;
    return @ptrCast(@alignCast(o.getUserData() orelse return null));
}


// The locks of the Inhibit portal --------------------------------------------

const max_text = 128;
/// The windows that one lock names at most (the windows of a process).
const max_windows = 8;

const Lock = struct {
    /// The id of the lock (the handle of the portal request), and the bus
    /// name of the caller.
    id: [max_text]u8 = undefined,
    id_len: usize = 0,
    sender: [max_text]u8 = undefined,
    sender_len: usize = 0,
    /// The exported handle of its window, while river did not answer.
    handle: [max_text]u8 = undefined,
    handle_len: usize = 0,
    /// The windows that the lock names: empty while unknown, or when it
    /// names no window.
    windows: [max_windows]?*Window = @splat(null),
    resolved: bool = false,

    fn id_of(self: *const Lock) []const u8 {
        return self.id[0..self.id_len];
    }
    fn sender_of(self: *const Lock) []const u8 {
        return self.sender[0..self.sender_len];
    }
    fn handle_of(self: *const Lock) []const u8 {
        return self.handle[0..self.handle_len];
    }
};

var locks: std.ArrayListUnmanaged(Lock) = .empty;

/// The prefix of the parent window of a portal request of a Wayland client.
const wayland_prefix = "wayland:";
/// The prefix of the process of a request without a parent window: the
/// backend of the portal finds the caller (kwm-portal, the inhibit bridge
/// of the sandboxes).
const pid_prefix = "pid:";

/// A lock of the Inhibit portal starts (AC6): `window` is the parent
/// window of the request ("wayland:" and an exported handle), or the
/// process of the caller ("pid:" and its pid, for all the windows of the
/// process); a lock with another window names no window.
pub fn inhibit_start(id: []const u8, sender: []const u8, window: []const u8) void {
    if (id.len > max_text or sender.len > max_text) return;
    inhibit_end(id, sender);
    var lock: Lock = .{};
    @memcpy(lock.id[0..id.len], id);
    lock.id_len = id.len;
    @memcpy(lock.sender[0..sender.len], sender);
    lock.sender_len = sender.len;
    const object = ctx.rwm_activity;
    if (mem.startsWith(u8, window, wayland_prefix) and window.len - wayland_prefix.len < max_text and object != null) {
        const handle = window[wayland_prefix.len..];
        @memcpy(lock.handle[0..handle.len], handle);
        lock.handle_len = handle.len;
        var buffer: [max_text + 1]u8 = undefined;
        const handle_z = std.fmt.bufPrintSentinel(&buffer, "{s}", .{handle}, 0) catch return;
        object.?.getExportedWindow(handle_z.ptr);
    } else if (mem.startsWith(u8, window, pid_prefix)) {
        lock.resolved = true;
        const pid = std.fmt.parseInt(i32, window[pid_prefix.len..], 10) catch 0;
        var n: usize = 0;
        var it = ctx.windows.safeIterator(.forward);
        while (it.next()) |w| {
            if (pid <= 0 or w.pid != pid or n == max_windows) continue;
            lock.windows[n] = w;
            n += 1;
        }
    } else {
        lock.resolved = true;
    }
    log.debug("lock {s} of {s} starts, window {s}", .{ id, sender, window });
    locks.append(ctx.gpa, lock) catch return;
    for (lock.windows) |w| if (w) |x| event(x, .lock_start);
}

/// The lock `id` of `sender` ends.
pub fn inhibit_end(id: []const u8, sender: []const u8) void {
    var i = locks.items.len;
    while (i > 0) {
        i -= 1;
        const lock = &locks.items[i];
        if (!mem.eql(u8, lock.id_of(), id) or !mem.eql(u8, lock.sender_of(), sender)) continue;
        end_lock(i);
    }
}

/// The bus name `sender` went: its locks end (AC6). tray.zig calls it from
/// NameOwnerChanged.
pub fn sender_gone(sender: []const u8) void {
    var i = locks.items.len;
    while (i > 0) {
        i -= 1;
        if (mem.eql(u8, locks.items[i].sender_of(), sender)) end_lock(i);
    }
}

fn end_lock(i: usize) void {
    const lock = locks.swapRemove(i);
    log.debug("lock {s} ends", .{lock.id_of()});
    for (lock.windows) |w| if (w) |window| event(window, .lock_end);
}

/// river gave the window of `handle`: the locks that wait for it name it.
fn resolve_locks(handle: []const u8, window: ?*Window) void {
    for (locks.items) |*lock| {
        if (lock.resolved or !mem.eql(u8, lock.handle_of(), handle)) continue;
        lock.resolved = true;
        lock.windows[0] = window;
        log.debug("lock {s}: window {?*}", .{ lock.id_of(), window });
        if (window) |w| event(w, .lock_start);
    }
}

/// `window` closes: its locks name no window any more.
pub fn window_gone(window: *Window) void {
    for (locks.items) |*lock| {
        for (&lock.windows) |*w| if (w.* == window) {
            w.* = null;
        };
    }
}
