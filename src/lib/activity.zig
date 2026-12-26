//! The activity of the windows, without Wayland objects (FEATURES.md AC): the
//! activation tokens of kwm, the decision of an activation request, the
//! busy state, the activity of a window, the windows of a notification, and
//! the phases of the spinner and of the blink. context.zig, window.zig and
//! the notification server apply these rules; proofs/activity/ is a model of
//! the decisions. `zig build test` runs the tests below.
//!
//! - A request to activate a window with a token that kwm made, not spent
//!   and not older than `token_ms`, presents the window; another request
//!   makes a window without the focus want attention (AC3, AC4).
//! - A window is busy while it holds an idle inhibitor or a lock of the
//!   Inhibit portal (AC6).
//! - A window without the focus gets activity when it wants attention, when
//!   a notification of it comes, or when it stops being busy; the focus ends
//!   the activity (AC7).

const std = @import("std");
const mem = std.mem;
const testing = std.testing;


/// The life of an activation token of kwm, in milliseconds: wlroots
/// forgets a token after 30 s too (AC2).
pub const token_ms: u64 = 30_000;

/// The time of one ball of the spinner, and of one phase of the blink, in
/// milliseconds (AC8, AC9).
pub const spinner_ms: u64 = 100;
pub const blink_ms: u64 = 500;

/// The balls of the spinner (AC8).
pub const spinner_balls: usize = 8;


/// The activation tokens that kwm made (AC2), at most `capacity`: a new
/// token takes the place of the oldest one.
pub fn Tokens(comptime capacity: usize) type {
    return struct {
        const Self = @This();
        const max_len = 64;

        const Entry = struct {
            buf: [max_len]u8 = undefined,
            len: usize = 0,
            made_ms: u64 = 0,
            spent: bool = true,
        };

        entries: [capacity]Entry = @splat(.{}),
        next: usize = 0,

        /// kwm made `token` at `now_ms`. A token longer than 64 bytes is
        /// not kept: kwm never takes it as its own.
        pub fn add(self: *Self, token: []const u8, now_ms: u64) void {
            if (token.len > max_len) return;
            const e = &self.entries[self.next];
            @memcpy(e.buf[0..token.len], token);
            e.len = token.len;
            e.made_ms = now_ms;
            e.spent = false;
            self.next = (self.next + 1) % capacity;
        }

        /// True when kwm made `token`, did not spend it, and made it at most
        /// `token_ms` before `now_ms`; the token is then spent (AC3).
        pub fn take(self: *Self, token: []const u8, now_ms: u64) bool {
            for (&self.entries) |*e| {
                if (e.spent or !mem.eql(u8, e.buf[0..e.len], token)) continue;
                e.spent = true;
                return now_ms -| e.made_ms <= token_ms;
            }
            return false;
        }
    };
}


/// What a request to activate a window does (AC3, AC4).
pub const Request = enum {
    /// The window shows and gets the focus (PR1).
    present,
    /// The window wants attention.
    attention,
    /// Nothing: the window has the focus.
    none,
};

/// The decision of a request to activate a window: `own` is true for a
/// token of kwm that `Tokens.take` accepted, `focused` when the window has
/// the focus. bind.py of proofs/activity reads the body.
pub fn on_activation(own: bool, focused: bool) Request {
    if (own) return .present;
    if (focused) return .none;
    return .attention;
}


/// The activity state of a window (AC6, AC7).
pub const State = struct {
    /// Its surfaces hold an idle inhibitor (AC1).
    idle: bool = false,
    /// The locks of the Inhibit portal that name it.
    locks: u32 = 0,
    /// It has activity: its tabs and its tag blink (AC9).
    activity: bool = false,
};

/// True while the window is busy: it shows the spinner (AC6, AC8). bind.py
/// of proofs/activity reads the line of the return.
pub fn busy(s: State) bool {
    return s.idle or s.locks > 0;
}

/// An event of the activity of a window.
pub const Event = union(enum) {
    /// A request to activate it that `on_activation` makes attention.
    attention,
    /// A notification of it (AC5).
    notification,
    /// Its idle inhibitors: held, or not.
    idle: bool,
    /// A lock of the Inhibit portal names it, or ends.
    lock_start,
    lock_end,
    /// It gets the focus.
    focus,
};

/// The state of a window after `event`; `focused` is true when the window
/// has the focus. bind.py of proofs/activity reads the lines of the
/// attention, of the focus and of the end of the busy state.
pub fn step(s: State, event: Event, focused: bool) State {
    var n = s;
    switch (event) {
        .attention, .notification => if (!focused) {
            n.activity = true;
        },
        .idle => |held| n.idle = held,
        .lock_start => n.locks +|= 1,
        .lock_end => n.locks -|= 1,
        .focus => n.activity = false,
    }
    if (busy(s) and !busy(n) and !focused) n.activity = true;
    return n;
}


/// The values of a notification for its windows (AC5).
pub const Sender = struct {
    /// The process that sent it. null: unknown.
    pid: ?i32,
    /// The key of its sandbox, or of the host (tabs.host_key, NT17).
    key: []const u8,
    /// The `desktop-entry` hint. null: none.
    desktop_entry: ?[]const u8,
    /// The application name.
    app_name: []const u8,
};

/// The values of a window for the windows of a notification.
pub const Candidate = struct {
    pid: ?i32,
    /// The key of its sandbox, or of the host. null: not known yet.
    key: ?[]const u8,
    app_id: ?[]const u8,
};

/// How well the window `c` matches the notification of `s` (AC5): 0 the
/// window of the process, 1 the app ID is the `desktop-entry` hint, 2 the
/// app ID is the application name without the case; 1 and 2 only in the
/// sandbox (or the host) of the notification. null: no match. The windows of
/// a notification are those with the lowest rank.
pub fn rank(c: Candidate, s: Sender) ?u2 {
    if (c.pid != null and s.pid != null and c.pid.? == s.pid.?) return 0;
    const key = c.key orelse return null;
    if (!mem.eql(u8, key, s.key)) return null;
    const app_id = c.app_id orelse return null;
    if (s.desktop_entry) |entry| if (mem.eql(u8, app_id, entry)) return 1;
    if (s.app_name.len > 0 and std.ascii.eqlIgnoreCase(app_id, s.app_name)) return 2;
    return null;
}


/// The application name of a notification without the prefix "NAME: "
/// that the bridge of a sandbox `sandbox` adds (mzde notify_host.rs), for
/// `rank`.
pub fn app_name_of(app_name: []const u8, sandbox: ?[]const u8) []const u8 {
    const name = sandbox orelse return app_name;
    if (app_name.len > name.len + 2 and mem.startsWith(u8, app_name, name) and mem.eql(u8, app_name[name.len .. name.len + 2], ": "))
        return app_name[name.len + 2 ..];
    return app_name;
}


/// The ball of the spinner that is bright at `now_ms` (AC8).
pub fn spinner_frame(now_ms: u64) usize {
    return @intCast((now_ms / spinner_ms) % spinner_balls);
}

/// True in the phase of the blink that shows the full look (AC9).
pub fn blink_on(now_ms: u64) bool {
    return (now_ms / blink_ms) % 2 == 0;
}


test "Tokens: a token of kwm once, and only for 30 s (AC2, AC3)" {
    var t: Tokens(4) = .{};
    t.add("abc", 1000);
    try testing.expect(!t.take("other", 1000));
    try testing.expect(t.take("abc", 2000));
    // A spent token is not kwm's any more.
    try testing.expect(!t.take("abc", 2000));
    t.add("old", 0);
    try testing.expect(!t.take("old", token_ms + 1));
    t.add("edge", 0);
    try testing.expect(t.take("edge", token_ms));
}

test "Tokens: a new token takes the place of the oldest one" {
    var t: Tokens(2) = .{};
    t.add("a", 0);
    t.add("b", 0);
    t.add("c", 0);
    try testing.expect(!t.take("a", 0));
    try testing.expect(t.take("b", 0));
    try testing.expect(t.take("c", 0));
    // A token longer than 64 bytes is never kwm's.
    const long: [65]u8 = @splat('x');
    t.add(&long, 0);
    try testing.expect(!t.take(&long, 0));
}

test "on_activation: a token of kwm presents, another one asks for attention (AC3, AC4)" {
    try testing.expectEqual(Request.present, on_activation(true, false));
    try testing.expectEqual(Request.present, on_activation(true, true));
    try testing.expectEqual(Request.attention, on_activation(false, false));
    try testing.expectEqual(Request.none, on_activation(false, true));
}

test "step: activity without the focus, and the focus ends it (AC7)" {
    var s: State = .{};
    s = step(s, .notification, true);
    try testing.expect(!s.activity);
    s = step(s, .attention, false);
    try testing.expect(s.activity);
    s = step(s, .focus, true);
    try testing.expect(!s.activity);
}

test "step: busy with an inhibitor or a lock; its end without the focus is activity (AC6, AC7)" {
    var s: State = .{};
    s = step(s, .lock_start, false);
    s = step(s, .{ .idle = true }, false);
    try testing.expect(busy(s) and !s.activity);
    s = step(s, .{ .idle = false }, false);
    try testing.expect(busy(s) and !s.activity);
    s = step(s, .lock_end, false);
    try testing.expect(!busy(s) and s.activity);
    // With the focus, the end of the busy state is no activity.
    s = step(.{}, .lock_start, true);
    s = step(s, .lock_end, true);
    try testing.expect(!busy(s) and !s.activity);
    // An end without a start keeps the count at 0.
    try testing.expectEqual(@as(u32, 0), step(.{}, .lock_end, false).locks);
}

test "rank: the process, then the desktop entry, then the application name, in the sandbox (AC5)" {
    const s: Sender = .{ .pid = 42, .key = "code", .desktop_entry = "com.mitchellh.ghostty.wspc_1", .app_name = "Ghostty" };
    try testing.expectEqual(@as(?u2, 0), rank(.{ .pid = 42, .key = "host", .app_id = "x" }, s));
    try testing.expectEqual(@as(?u2, 1), rank(.{ .pid = 7, .key = "code", .app_id = "com.mitchellh.ghostty.wspc_1" }, s));
    try testing.expectEqual(@as(?u2, 2), rank(.{ .pid = null, .key = "code", .app_id = "ghostty" }, s));
    // Another sandbox, or an unknown one, does not match by name.
    try testing.expectEqual(@as(?u2, null), rank(.{ .pid = null, .key = "work", .app_id = "ghostty" }, s));
    try testing.expectEqual(@as(?u2, null), rank(.{ .pid = null, .key = null, .app_id = "ghostty" }, s));
    try testing.expectEqual(@as(?u2, null), rank(.{ .pid = 7, .key = "code", .app_id = "zed" }, s));
}

test "app_name_of: the prefix of the sandbox goes" {
    try testing.expectEqualStrings("Ghostty", app_name_of("code: Ghostty", "code"));
    try testing.expectEqualStrings("code: Ghostty", app_name_of("code: Ghostty", null));
    try testing.expectEqualStrings("work: Ghostty", app_name_of("work: Ghostty", "code"));
    try testing.expectEqualStrings("code: ", app_name_of("code: ", "code"));
}

test "spinner_frame and blink_on: the phases" {
    try testing.expectEqual(@as(usize, 0), spinner_frame(0));
    try testing.expectEqual(@as(usize, 1), spinner_frame(100));
    try testing.expectEqual(@as(usize, 0), spinner_frame(800));
    try testing.expect(blink_on(0) and blink_on(499) and !blink_on(500) and blink_on(1000));
}
