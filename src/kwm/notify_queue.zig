//! The notifications: the lists waiting, displayed and history, without
//! Wayland and D-Bus objects. notify_bus.zig gives the calls of the clients
//! and of the control methods, notify_view.zig draws the displayed list.
//! This is src/queues.c of dunst 1.13.2 with the constants of
//! notify_constants.zig. Refer to doc/dunst.md, section 4.
//!
//! The changes from dunst repair its defects (doc/dunst.md, section 16, and
//! proofs/dunst-queue):
//!
//! - D-1: an unknown replaces_id moves the ID counter past it, and removes a
//!   history entry with that ID, so two notifications never share an ID.
//! - D-2: the swap of step 5 takes the first ready waiting notification.
//!   With one pause for all, either all waiting notifications are ready or
//!   none is.
//! - D-4: the sound of a notification plays once, when it arrives or when it
//!   replaces a shown one; never when it shows again.
//! - D-6, D-7: no lock and no position check here; notify_bus.zig checks the
//!   position against the displayed list.
//! - A replace sorts the list again (dunst keeps the old place, also when the
//!   urgency changes).
//! - A stack tag or a duplicate replaces only a notification of the same
//!   sandbox, so a sandbox cannot replace a notification of the host.
//! - close_all closes the displayed notifications, not the waiting ones.
//!
//! The times are milliseconds of a monotonic clock (`now`). `zig build test`
//! runs the tests below.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

const constants = @import("notify_constants.zig");
const text = @import("notify_text.zig");
const buttons = @import("notify_buttons.zig");

pub const Urgency = enum(u8) { low = 0, normal = 1, critical = 2 };

/// The reasons of NotificationClosed.
pub const Reason = enum(u32) { expired = 1, dismissed = 2, closed = 3, undefined = 4 };

pub const Action = struct {
    key: []const u8,
    label: []const u8,
};

/// The hint image-data: the pixels of an image, as the notification
/// specification gives them (RGB or RGBA, 8 bits).
pub const Image = struct {
    width: i32,
    height: i32,
    rowstride: i32,
    has_alpha: bool,
    channels: i32,
    data: []const u8,

    /// The size and the length of the data agree.
    pub fn valid(self: Image) bool {
        if (self.width <= 0 or self.height <= 0 or self.width > 1024 or self.height > 1024) return false;
        const channels: i32 = if (self.has_alpha) 4 else 3;
        if (self.channels != channels or self.rowstride < self.width * channels) return false;
        const needed = @as(usize, @intCast(self.rowstride)) * @as(usize, @intCast(self.height - 1)) +
            @as(usize, @intCast(self.width * channels));
        return self.data.len >= needed;
    }
};

/// The app_name of a notification whose client gave none (dunst).
pub const unknown_app = "unknown";

/// The colors of the hints fgcolor, bgcolor and hlcolor of dunst. kwm does
/// not take frcolor: the frame of a notification is the frame of a
/// palette window, in the colors of its theme (notify_colors.zig).
pub const Colors = struct {
    fg: ?u32 = null,
    bg: ?u32 = null,
    highlight: ?u32 = null,
};

/// The sandbox of the process that sent the notification, from its cgroup.
pub const Sandbox = struct {
    name: []const u8,
    color: u32,
    /// The GTK themes of the sandbox (sandbox.Info): the notification has
    /// the colors of the theme of the sandbox (notify_colors.theme_of).
    gtk_theme: ?[]const u8 = null,
    gtk_theme_dark: ?[]const u8 = null,
};

/// A call of Notify, decoded. `create` copies the slices.
pub const Request = struct {
    app_name: []const u8 = "",
    replaces_id: u32 = 0,
    app_icon: []const u8 = "",
    summary: []const u8 = "",
    body: []const u8 = "",
    actions: []const Action = &.{},
    urgency: Urgency = .normal,
    category: []const u8 = "",
    desktop_entry: []const u8 = "",
    /// The hint value: null without it.
    progress: ?i32 = null,
    stack_tag: []const u8 = "",
    image: ?Image = null,
    /// expire_timeout of Notify, in ms. Negative: the timeout of the urgency.
    expire_timeout: i32 = -1,
    colors: Colors = .{},
    /// The unique bus name of the client, for its signals.
    sender: []const u8 = "",
    pid: i32 = 0,
    sandbox: ?Sandbox = null,
};

/// The speed of a timeout: in `num` ms of the clock, `den` ms of the timeout
/// go. The view gives each displayed notification the speed of its place on
/// the screen (`at_place`).
pub const Speed = struct {
    num: i64,
    den: i64,

    pub const full: Speed = .{ .num = 1, .den = 1 };

    /// The speed of a notification whose top is at `y`, in a column from
    /// `top` (the place of the first notification) to `bottom` (the bottom
    /// of the screen): full at `top`, 0 at `bottom` and below. A
    /// notification below the screen does not expire until it moves up.
    pub fn at_place(y: i32, top: i32, bottom: i32) Speed {
        if (bottom <= top) return full;
        return .{ .num = std.math.clamp(bottom - y, 0, bottom - top), .den = bottom - top };
    }

    pub fn eql(a: Speed, b: Speed) bool {
        return a.num * b.den == b.num * a.den;
    }

    /// The time of the timeout that goes in `ms` of the clock.
    fn scale(self: Speed, ms: i64) i64 {
        return @divFloor(ms * self.num, self.den);
    }

    /// The time of the clock in which `ms` of the timeout go, or null at
    /// the speed 0: the first time with `scale` >= `ms`.
    fn clock(self: Speed, ms: i64) ?i64 {
        if (ms <= 0) return 0;
        if (self.num <= 0) return null;
        return @divFloor(ms * self.den + self.num - 1, self.num);
    }
};

pub const Notification = struct {
    arena: std.heap.ArenaAllocator,
    id: u32,
    app_name: []const u8,
    summary: []const u8,
    body: []const u8,
    /// The icon name or path of the client (image-path, else app_icon).
    icon: []const u8,
    image: ?Image,
    category: []const u8,
    desktop_entry: []const u8,
    stack_tag: []const u8,
    actions: []const Action,
    /// The body, with its markup.
    spans: []const text.Span,
    /// The URLs of the links, the images and the text.
    urls: []const text.Url,
    urgency: Urgency,
    progress: ?i32,
    /// The time on the screen; 0: until the user closes it.
    timeout: i64,
    /// The arrival, on the monotonic clock and on the wall clock (seconds).
    timestamp: i64,
    wall: i64,
    /// The time of the timeout that went before `mark`. From `mark`, the
    /// timeout goes at `speed` (`Queue.elapsed`). A new display sets
    /// `spent` to 0 and `mark` to the time of the display.
    spent: i64 = 0,
    mark: i64 = 0,
    speed: Speed = .full,
    dup_count: u32 = 0,
    sender: []const u8,
    pid: i32,
    sandbox: ?Sandbox,
    colors: Colors,
    /// NotificationClosed was not sent yet: the client listens.
    valid: bool = true,
    /// It came back from the history: it sends no NotificationClosed.
    redisplayed: bool = false,
    /// Its sound played.
    sounded: bool = false,
    /// The pointer was on it once: a critical one does not flash after that
    /// (notify_colors.zig). A replace is a new notification and flashes
    /// again, as its sound plays again, but not while the pointer is on it.
    seen: bool = false,
    /// A click closes it in the next update.
    closing: ?Reason = null,

    fn create(gpa: Allocator, req: Request, id: u32, now: i64, wall: i64) !*Notification {
        const n = try gpa.create(Notification);
        errdefer gpa.destroy(n);
        n.arena = .init(gpa);
        errdefer n.arena.deinit();
        const a = n.arena.allocator();

        const body = req.body[0..@min(req.body.len, constants.max_text)];
        var spans: std.ArrayList(text.Span) = .empty;
        var urls: std.ArrayList(text.Url) = .empty;
        try text.parse_markup(a, body, &spans, &urls);
        // The plain URLs of the summary and of the text of the body.
        try text.extract_urls(a, req.summary, &urls);
        for (spans.items) |span| try text.extract_urls(a, span.text, &urls);

        const actions = try a.alloc(Action, req.actions.len);
        for (req.actions, actions) |src, *dst| dst.* = .{ .key = try a.dupe(u8, src.key), .label = try a.dupe(u8, src.label) };

        const image: ?Image = if (req.image) |img| if (img.valid()) .{
            .width = img.width,
            .height = img.height,
            .rowstride = img.rowstride,
            .has_alpha = img.has_alpha,
            .channels = img.channels,
            .data = try a.dupe(u8, img.data),
        } else null else null;

        n.* = .{
            .arena = n.arena,
            .id = id,
            .app_name = try a.dupe(u8, if (req.app_name.len > 0) req.app_name else unknown_app),
            .summary = try a.dupe(u8, req.summary[0..@min(req.summary.len, constants.max_text)]),
            .body = try a.dupe(u8, body),
            .icon = try a.dupe(u8, req.app_icon),
            .image = image,
            .category = try a.dupe(u8, req.category),
            .desktop_entry = try a.dupe(u8, req.desktop_entry),
            .stack_tag = try a.dupe(u8, req.stack_tag),
            .actions = actions,
            .spans = spans.items,
            .urls = urls.items,
            .urgency = req.urgency,
            .progress = if (req.progress) |p| if (p >= 0) p else null else null,
            .timeout = if (req.expire_timeout < 0) default_timeout(req.urgency) else req.expire_timeout,
            .timestamp = now,
            .wall = wall,
            .sender = try a.dupe(u8, req.sender),
            .pid = req.pid,
            .sandbox = if (req.sandbox) |s| .{
                .name = try a.dupe(u8, s.name),
                .color = s.color,
                .gtk_theme = if (s.gtk_theme) |t| try a.dupe(u8, t) else null,
                .gtk_theme_dark = if (s.gtk_theme_dark) |t| try a.dupe(u8, t) else null,
            } else null,
            .colors = req.colors,
        };
        return n;
    }

    /// The timeout starts again at `now`, with all its time.
    fn restart(self: *Notification, now: i64) void {
        self.spent = 0;
        self.mark = now;
    }

    fn destroy(self: *Notification, gpa: Allocator) void {
        self.arena.deinit();
        gpa.destroy(self);
    }

    pub fn sandbox_name(self: *const Notification) []const u8 {
        return if (self.sandbox) |s| s.name else "";
    }

    /// The image or the icon name, for the comparison of duplicates.
    fn same_icon(a: *const Notification, b: *const Notification) bool {
        if (a.image != null and b.image != null) {
            const x = a.image.?;
            const y = b.image.?;
            return x.width == y.width and x.height == y.height and mem.eql(u8, x.data, y.data);
        }
        if (a.icon.len > 0 and b.icon.len > 0 and a.image == null and b.image == null) return mem.eql(u8, a.icon, b.icon);
        // A notification without an icon matches any icon (dunst).
        return true;
    }

    /// The text of the notification for the history: the summary, a new line
    /// and the body without its markup.
    pub fn write_message(self: *const Notification, w: *std.Io.Writer) !void {
        try w.writeAll(self.summary);
        if (self.spans.len > 0) try w.writeByte('\n');
        for (self.spans) |span| try w.writeAll(span.text);
    }
};

fn default_timeout(urgency: Urgency) i64 {
    return switch (urgency) {
        .low => constants.timeout_low,
        .normal => constants.timeout_normal,
        .critical => constants.timeout_critical,
    };
}

/// A NotificationClosed to send. `sender` is owned by the queue until
/// `take_closed`.
pub const Closed = struct {
    id: u32,
    reason: Reason,
    sender: []const u8,
};

/// What a click or a call to the action of a notification does (dunst
/// notification_do_action).
pub const Choice = union(enum) {
    none,
    /// Send ActionInvoked with this key.
    invoke: []const u8,
    /// Show the menu of the actions and of the URLs (`menu_rows`).
    menu,
    /// Open this URL.
    open: []const u8,
};

pub fn choice(n: *const Notification) Choice {
    if (n.valid and n.actions.len > 0) {
        for (n.actions) |action| if (mem.eql(u8, action.key, "default")) return .{ .invoke = action.key };
        if (n.actions.len == 1) return .{ .invoke = n.actions[0].key };
        return .menu;
    }
    if (n.urls.len == 1) return .{ .open = n.urls[0].url };
    if (n.urls.len > 1) return .menu;
    return .none;
}

/// The number of buttons of `n` (notify_buttons.zig): the actions other than
/// "default", while the client can get them.
pub fn button_count(n: *const Notification) usize {
    if (!n.valid) return 0;
    var count: usize = 0;
    for (n.actions) |action| {
        if (buttons.has_button(action.key)) count += 1;
    }
    return count;
}

/// What a left click on the body of `n` does. A notification with buttons is
/// as a dialog: its buttons give the actions, and the body gives only the
/// action "default", else its URLs. Without buttons, as `choice`.
pub fn click_choice(n: *const Notification) Choice {
    if (button_count(n) == 0) return choice(n);
    for (n.actions) |action| if (mem.eql(u8, action.key, "default")) return .{ .invoke = action.key };
    if (n.urls.len == 1) return .{ .open = n.urls[0].url };
    if (n.urls.len > 1) return .menu;
    return .none;
}

/// A row of the menu of `n`: an action, then the URLs.
pub const Row = union(enum) {
    action: Action,
    url: text.Url,
};

pub fn menu_row(n: *const Notification, index: usize) ?Row {
    const actions = if (n.valid) n.actions else &.{};
    if (index < actions.len) return .{ .action = actions[index] };
    const u = index - actions.len;
    if (u < n.urls.len) return .{ .url = n.urls[u] };
    return null;
}

pub fn menu_len(n: *const Notification) usize {
    return (if (n.valid) n.actions.len else 0) + n.urls.len;
}


pub const Queue = struct {
    gpa: Allocator,
    waiting: std.ArrayList(*Notification) = .empty,
    displayed: std.ArrayList(*Notification) = .empty,
    /// Oldest first.
    history: std.ArrayList(*Notification) = .empty,
    /// The last ID that kwm gave.
    next_id: u32 = 0,
    paused: bool = false,
    /// NotificationClosed signals to send.
    closed: std.ArrayList(Closed) = .empty,
    /// The IDs of the notifications whose sound plays now.
    sounds: std.ArrayList(u32) = .empty,
    /// The lists changed since the last `clean`.
    dirty: bool = false,
    /// The ID of the displayed notification below the pointer. The queue
    /// keeps the ID, not a flag of the notification, so that a replace (the
    /// same ID) keeps it.
    hovered: ?u32 = null,
    /// The pointer is on a notification since this time: the timeouts of
    /// all displayed notifications halt (`halt`).
    halted_at: ?i64 = null,

    pub fn init(gpa: Allocator) Queue {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Queue) void {
        for ([_]*std.ArrayList(*Notification){ &self.waiting, &self.displayed, &self.history }) |list| {
            for (list.items) |n| n.destroy(self.gpa);
            list.deinit(self.gpa);
        }
        for (self.closed.items) |c| self.gpa.free(c.sender);
        self.closed.deinit(self.gpa);
        self.sounds.deinit(self.gpa);
    }

    /// The order of the lists: critical, normal, low, then the older ID.
    pub fn before(a: *const Notification, b: *const Notification) bool {
        if (a.urgency != b.urgency) return @intFromEnum(a.urgency) > @intFromEnum(b.urgency);
        return a.id < b.id;
    }

    fn insert_sorted(self: *Queue, list: *std.ArrayList(*Notification), n: *Notification) !void {
        var i: usize = 0;
        while (i < list.items.len and before(list.items[i], n)) i += 1;
        try list.insert(self.gpa, i, n);
    }

    fn sort(list: *std.ArrayList(*Notification)) void {
        mem.sort(*Notification, list.items, {}, struct {
            fn lt(_: void, a: *Notification, b: *Notification) bool {
                return before(a, b);
            }
        }.lt);
    }

    fn play(self: *Queue, n: *Notification) void {
        if (n.sounded) return;
        n.sounded = true;
        self.sounds.append(self.gpa, n.id) catch {};
    }

    /// Send NotificationClosed for `n`, once, unless it came back from the
    /// history. Its actions go away (dunst signal_notification_closed).
    fn signal_closed(self: *Queue, n: *Notification, reason: Reason) void {
        if (!n.valid or n.redisplayed) {
            n.valid = false;
            return;
        }
        n.valid = false;
        n.actions = &.{};
        const sender = self.gpa.dupe(u8, n.sender) catch return;
        self.closed.append(self.gpa, .{ .id = n.id, .reason = reason, .sender = sender }) catch self.gpa.free(sender);
    }

    /// Give the NotificationClosed signals to send. The caller frees the
    /// senders with the allocator of the queue and the list.
    pub fn take_closed(self: *Queue) std.ArrayList(Closed) {
        const result = self.closed;
        self.closed = .empty;
        return result;
    }

    /// A new notification. Returns its ID. The ID is `replaces_id` when the
    /// request has one.
    pub fn notify(self: *Queue, req: Request, now: i64, wall: i64) !u32 {
        self.dirty = true;
        if (req.replaces_id != 0) {
            const id = req.replaces_id;
            for ([_]*std.ArrayList(*Notification){ &self.displayed, &self.waiting }) |list| {
                for (list.items, 0..) |old, i| {
                    if (old.id != id) continue;
                    const n = try Notification.create(self.gpa, req, id, now, wall);
                    n.dup_count = old.dup_count;
                    list.items[i] = n;
                    if (list == &self.displayed) {
                        n.restart(now);
                        self.play(n);
                    }
                    old.destroy(self.gpa);
                    sort(list);
                    return id;
                }
            }
            // D-1: no notification has this ID. Keep the IDs unique.
            const n = try Notification.create(self.gpa, req, id, now, wall);
            errdefer n.destroy(self.gpa);
            self.remove_history(id);
            self.next_id = @max(self.next_id, id);
            try self.insert_sorted(&self.waiting, n);
            return id;
        }

        self.next_id +%= 1;
        if (self.next_id == 0) self.next_id = 1;
        const n = try Notification.create(self.gpa, req, self.next_id, now, wall);
        errdefer n.destroy(self.gpa);

        // A stack tag, then a duplicate, replaces an older notification.
        for ([_]*std.ArrayList(*Notification){ &self.displayed, &self.waiting }) |list| {
            for (list.items, 0..) |old, i| {
                if (!stacks(old, n)) continue;
                n.dup_count = old.dup_count;
                self.replace(list, i, n, now);
                return n.id;
            }
        }
        for ([_]*std.ArrayList(*Notification){ &self.displayed, &self.waiting }) |list| {
            for (list.items, 0..) |old, i| {
                if (!duplicates(old, n)) continue;
                // A new progress is an update, not a duplicate.
                n.dup_count = if (old.progress == n.progress) old.dup_count + 1 else old.dup_count;
                self.replace(list, i, n, now);
                return n.id;
            }
        }
        try self.insert_sorted(&self.waiting, n);
        return n.id;
    }

    /// `n` takes the place of the notification at `i` of `list`, which
    /// closes as expired.
    fn replace(self: *Queue, list: *std.ArrayList(*Notification), i: usize, n: *Notification, now: i64) void {
        const old = list.items[i];
        list.items[i] = n;
        self.signal_closed(old, .expired);
        if (list == &self.displayed) {
            n.restart(now);
            self.play(n);
        }
        old.destroy(self.gpa);
        sort(list);
    }

    fn stacks(old: *const Notification, new: *const Notification) bool {
        return new.stack_tag.len > 0 and mem.eql(u8, old.stack_tag, new.stack_tag) and
            mem.eql(u8, old.app_name, new.app_name) and
            mem.eql(u8, old.sandbox_name(), new.sandbox_name());
    }

    fn duplicates(old: *const Notification, new: *const Notification) bool {
        return mem.eql(u8, old.app_name, new.app_name) and
            mem.eql(u8, old.summary, new.summary) and
            mem.eql(u8, old.body, new.body) and
            old.urgency == new.urgency and
            mem.eql(u8, old.sandbox_name(), new.sandbox_name()) and
            Notification.same_icon(old, new);
    }

    pub fn find(self: *const Queue, id: u32) ?*Notification {
        for ([_]*const std.ArrayList(*Notification){ &self.displayed, &self.waiting, &self.history }) |list| {
            for (list.items) |n| if (n.id == id) return n;
        }
        return null;
    }

    fn push_history(self: *Queue, n: *Notification) void {
        if (self.hovered == n.id) self.hovered = null;
        n.closing = null;
        if (self.history.items.len >= constants.history_length) {
            const oldest = self.history.orderedRemove(0);
            oldest.destroy(self.gpa);
        }
        self.history.append(self.gpa, n) catch n.destroy(self.gpa);
    }

    /// Close the notification `id` of the displayed or the waiting list: it
    /// goes to the history. False: no such notification.
    pub fn close(self: *Queue, id: u32, reason: Reason) bool {
        for ([_]*std.ArrayList(*Notification){ &self.displayed, &self.waiting }) |list| {
            for (list.items, 0..) |n, i| {
                if (n.id != id) continue;
                _ = list.orderedRemove(i);
                self.signal_closed(n, reason);
                self.push_history(n);
                self.dirty = true;
                return true;
            }
        }
        return false;
    }

    /// Close the first displayed notification.
    pub fn close_top(self: *Queue) bool {
        if (self.displayed.items.len == 0) return false;
        return self.close(self.displayed.items[0].id, .dismissed);
    }

    /// Close all displayed notifications.
    pub fn close_all(self: *Queue) void {
        while (self.displayed.items.len > 0) _ = self.close(self.displayed.items[0].id, .dismissed);
    }

    /// A click closes `id` in the next update.
    pub fn mark_closing(self: *Queue, id: u32, reason: Reason) void {
        for (self.displayed.items) |n| if (n.id == id) {
            n.closing = reason;
            self.dirty = true;
        };
    }

    /// The pointer is on the displayed notification `id`, or on none.
    pub fn hover(self: *Queue, id: ?u32, now: i64) void {
        self.hovered = id;
        for (self.displayed.items) |n| {
            if (id == n.id) n.seen = true;
        }
        self.halt(now);
    }

    /// While the pointer is on a notification, the timeouts of all displayed
    /// notifications halt. When the pointer leaves, each one continues with
    /// the time that stayed. A notification that showed during the halt
    /// starts now.
    fn halt(self: *Queue, now: i64) void {
        if (self.hovered != null) {
            if (self.halted_at != null) return;
            for (self.displayed.items) |n| self.rebase(n, now);
            self.halted_at = now;
            return;
        }
        if (self.halted_at == null) return;
        self.halted_at = null;
        for (self.displayed.items) |n| n.mark = now;
    }

    /// Keep the time of the timeout of `n` that went until `now` in
    /// `spent`: from `now` it can go at another speed.
    fn rebase(self: *const Queue, n: *Notification, now: i64) void {
        n.spent = self.elapsed(n, now);
        n.mark = now;
    }

    /// The time of the timeout of `n` that went at `now`: not the time of a
    /// halt, and at the speed of its place on the screen.
    pub fn elapsed(self: *const Queue, n: *const Notification, now: i64) i64 {
        if (self.halted_at != null) return n.spent;
        return n.spent + n.speed.scale(@max(0, now - n.mark));
    }

    /// The first time at which `elapsed` of `n` is `ms` or more, or null:
    /// not while the timeouts halt or `n` has the speed 0.
    pub fn time_of(self: *const Queue, n: *const Notification, ms: i64) ?i64 {
        if (self.halted_at != null) return null;
        return n.mark + (n.speed.clock(ms - n.spent) orelse return null);
    }

    /// The time at which `n` expires, or null.
    fn expiry(self: *const Queue, n: *const Notification) ?i64 {
        if (n.timeout <= 0) return null;
        return self.time_of(n, n.timeout + 1);
    }

    /// The timeout of the displayed notification `n` goes at `speed` from
    /// `now`. Returns true when the speed changed: the time of the next
    /// expiry can change.
    pub fn set_speed(self: *Queue, n: *Notification, speed: Speed, now: i64) bool {
        if (n.speed.eql(speed)) return false;
        self.rebase(n, now);
        n.speed = speed;
        return true;
    }

    pub fn set_paused(self: *Queue, paused: bool) void {
        if (self.paused == paused) return;
        self.paused = paused;
        self.dirty = true;
    }

    /// The newest notification of the history shows again, and does not
    /// expire. False: the history is empty.
    pub fn show_last(self: *Queue) bool {
        const n = self.history.pop() orelse return false;
        self.redisplay(n);
        return true;
    }

    /// The notification `id` of the history shows again.
    pub fn show(self: *Queue, id: u32) bool {
        for (self.history.items, 0..) |n, i| {
            if (n.id != id) continue;
            _ = self.history.orderedRemove(i);
            self.redisplay(n);
            return true;
        }
        return false;
    }

    fn redisplay(self: *Queue, n: *Notification) void {
        n.redisplayed = true;
        n.timeout = 0;
        self.dirty = true;
        self.insert_sorted(&self.waiting, n) catch n.destroy(self.gpa);
    }

    fn remove_history(self: *Queue, id: u32) void {
        var i: usize = 0;
        while (i < self.history.items.len) {
            if (self.history.items[i].id == id) {
                self.history.orderedRemove(i).destroy(self.gpa);
                self.dirty = true;
            } else i += 1;
        }
    }

    /// Remove the notification `id` from the history.
    pub fn remove(self: *Queue, id: u32) bool {
        const before_len = self.history.items.len;
        self.remove_history(id);
        return self.history.items.len != before_len;
    }

    /// Remove all notifications of the history. Returns how many.
    pub fn clear_history(self: *Queue) u32 {
        const count: u32 = @intCast(self.history.items.len);
        for (self.history.items) |n| n.destroy(self.gpa);
        self.history.clearRetainingCapacity();
        if (count > 0) self.dirty = true;
        return count;
    }

    /// The number of notifications that show at most now: one less than the
    /// limit when the last row is "(N more)".
    pub fn current_limit(self: *const Queue) usize {
        const total = self.displayed.items.len + self.waiting.items.len;
        if (constants.indicate_hidden and constants.limit > 1 and total > constants.limit) return constants.limit - 1;
        return constants.limit;
    }

    /// The notifications that wait and do not show: the "(N more)" row.
    pub fn hidden(self: *const Queue) usize {
        if (!constants.indicate_hidden or self.displayed.items.len == 0) return 0;
        return self.waiting.items.len;
    }

    /// The steps of dunst queues_update.
    pub fn update(self: *Queue, now: i64) void {
        // 1. The displayed notifications: closed by a click, expired, or
        // paused.
        self.halt(now);
        var i: usize = 0;
        while (i < self.displayed.items.len) {
            const n = self.displayed.items[i];
            if (n.closing) |reason| {
                _ = self.close(n.id, reason);
                continue;
            }
            if (self.hovered == n.id) n.seen = true;
            if (self.halted_at == null and n.timeout > 0 and self.elapsed(n, now) > n.timeout) {
                _ = self.close(n.id, .expired);
                continue;
            }
            if (self.paused) {
                _ = self.displayed.orderedRemove(i);
                self.insert_sorted(&self.waiting, n) catch n.destroy(self.gpa);
                self.dirty = true;
                continue;
            }
            i += 1;
        }
        if (self.paused) return;

        // 2. and 3. From the head of the waiting list into the display.
        const lim = self.current_limit();
        while (self.displayed.items.len < lim and self.waiting.items.len > 0) {
            const n = self.waiting.orderedRemove(0);
            self.show_now(n, now);
        }

        // 4. Not more than the limit.
        while (self.displayed.items.len > lim) {
            const n = self.displayed.pop().?;
            self.insert_sorted(&self.waiting, n) catch n.destroy(self.gpa);
            self.dirty = true;
        }

        // 5. A more important waiting notification takes the place of the
        // last displayed one. All waiting notifications are ready (D-2).
        while (lim > 0 and self.displayed.items.len == lim and self.waiting.items.len > 0) {
            const last = self.displayed.items[self.displayed.items.len - 1];
            if (!before(self.waiting.items[0], last)) break;
            const n = self.waiting.orderedRemove(0);
            _ = self.displayed.pop();
            self.insert_sorted(&self.waiting, last) catch last.destroy(self.gpa);
            self.show_now(n, now);
        }
    }

    fn show_now(self: *Queue, n: *Notification, now: i64) void {
        n.restart(now);
        if (self.hovered == n.id) self.hovered = null;
        self.play(n);
        self.dirty = true;
        self.insert_sorted(&self.displayed, n) catch n.destroy(self.gpa);
    }

    /// The time of the next change of the display (an expiry, or a change of
    /// the age text), or null.
    pub fn next_change(self: *const Queue, now: i64) ?i64 {
        var next: ?i64 = null;
        for (self.displayed.items) |n| {
            if (self.expiry(n)) |at| next = if (next) |t| @min(t, at) else at;
            const shows_age = now - n.timestamp >= constants.show_age_after;
            const at = if (shows_age) now + 1000 - @mod(now, 1000) else n.timestamp + constants.show_age_after;
            next = if (next) |t| @min(t, at) else at;
        }
        if (next) |t| return @max(t, now);
        return null;
    }

    /// The displayed notification at `position`, 0 at the top.
    pub fn displayed_at(self: *const Queue, position: usize) ?*Notification {
        return if (position < self.displayed.items.len) self.displayed.items[position] else null;
    }
};


// Tests.

fn ids(list: []const *Notification, buffer: []u32) []const u32 {
    for (list, 0..) |n, i| buffer[i] = n.id;
    return buffer[0..list.len];
}

fn expect_ids(expected: []const u32, list: []const *Notification) !void {
    var buffer: [64]u32 = undefined;
    try testing.expectEqualSlices(u32, expected, ids(list, &buffer));
}

test "IDs start at 1 and a replace keeps the ID" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    try testing.expectEqual(@as(u32, 1), try q.notify(.{ .summary = "a" }, 0, 0));
    try testing.expectEqual(@as(u32, 2), try q.notify(.{ .summary = "b" }, 0, 0));
    q.update(0);
    try expect_ids(&.{ 1, 2 }, q.displayed.items);
    try testing.expectEqual(@as(u32, 1), try q.notify(.{ .summary = "a2", .replaces_id = 1, .urgency = .critical }, 5, 0));
    // The replace sorts again: the critical one is first.
    try expect_ids(&.{ 1, 2 }, q.displayed.items);
    try testing.expectEqualStrings("a2", q.displayed.items[0].summary);
    try testing.expectEqual(@as(i64, 5), q.displayed.items[0].mark);
    // No NotificationClosed for a replace.
    try testing.expectEqual(@as(usize, 0), q.closed.items.len);
}

test "D-1: an unknown replaces_id keeps the IDs unique" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    try testing.expectEqual(@as(u32, 3), try q.notify(.{ .summary = "x", .replaces_id = 3 }, 0, 0));
    try testing.expectEqual(@as(u32, 4), try q.notify(.{ .summary = "y" }, 0, 0));
    try testing.expectEqual(@as(u32, 5), try q.notify(.{ .summary = "z" }, 0, 0));
    q.update(0);
    // A closed notification in the history: a replace of its ID removes it.
    try testing.expect(q.close(4, .closed));
    try expect_ids(&.{4}, q.history.items);
    try testing.expectEqual(@as(u32, 4), try q.notify(.{ .summary = "y2", .replaces_id = 4 }, 1, 0));
    try expect_ids(&.{}, q.history.items);
    q.update(1);
    try expect_ids(&.{ 3, 4, 5 }, q.displayed.items);
}

test "the order: critical, normal, low, then the older ID" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "1", .urgency = .low }, 0, 0);
    _ = try q.notify(.{ .summary = "2", .urgency = .normal }, 0, 0);
    _ = try q.notify(.{ .summary = "3", .urgency = .critical }, 0, 0);
    _ = try q.notify(.{ .summary = "4", .urgency = .normal }, 0, 0);
    q.update(0);
    try expect_ids(&.{ 3, 2, 4, 1 }, q.displayed.items);
}

test "a stack tag replaces the notification of the same app and sandbox" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .app_name = "vol", .summary = "10%", .stack_tag = "v", .sender = ":1.5" }, 0, 0);
    q.update(0);
    // Another sandbox with the same app name and tag does not replace it.
    _ = try q.notify(.{ .app_name = "vol", .summary = "x", .stack_tag = "v", .sandbox = .{ .name = "web", .color = 0 } }, 1, 0);
    try testing.expectEqual(@as(usize, 2), q.displayed.items.len + q.waiting.items.len);
    const id = try q.notify(.{ .app_name = "vol", .summary = "20%", .stack_tag = "v" }, 2, 0);
    try testing.expectEqual(@as(u32, 3), id);
    try expect_ids(&.{3}, q.displayed.items);
    try testing.expectEqual(@as(usize, 1), q.closed.items.len);
    try testing.expectEqual(@as(u32, 1), q.closed.items[0].id);
    try testing.expectEqual(Reason.expired, q.closed.items[0].reason);
    try testing.expectEqualStrings(":1.5", q.closed.items[0].sender);
    // The replaced one is gone, not in the history.
    try testing.expectEqual(@as(usize, 0), q.history.items.len);
}

test "duplicates count, a new progress is an update" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .app_name = "a", .summary = "s", .body = "b" }, 0, 0);
    _ = try q.notify(.{ .app_name = "a", .summary = "s", .body = "b" }, 0, 0);
    _ = try q.notify(.{ .app_name = "a", .summary = "s", .body = "b" }, 0, 0);
    try expect_ids(&.{3}, q.waiting.items);
    try testing.expectEqual(@as(u32, 2), q.waiting.items[0].dup_count);
    _ = try q.notify(.{ .app_name = "a", .summary = "s", .body = "b", .progress = 50 }, 0, 0);
    try testing.expectEqual(@as(u32, 2), q.waiting.items[0].dup_count);
    try testing.expectEqual(@as(?i32, 50), q.waiting.items[0].progress);
    // Another icon is another notification.
    _ = try q.notify(.{ .app_name = "a", .summary = "s", .body = "b", .app_icon = "x" }, 0, 0);
    _ = try q.notify(.{ .app_name = "a", .summary = "s", .body = "b", .app_icon = "y" }, 0, 0);
    try testing.expectEqual(@as(usize, 2), q.waiting.items.len);
}

test "the limit: 19 rows and (N more) with 21 notifications" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    for (0..21) |_| _ = try q.notify(.{ .summary = "n", .body = "different" ++ "" }, 0, 0);
    // The duplicates stack: use different bodies.
    try testing.expectEqual(@as(usize, 1), q.waiting.items.len);
    q.deinit();
    q = .init(testing.allocator);
    var buffer: [8]u8 = undefined;
    for (0..21) |i| _ = try q.notify(.{ .summary = std.fmt.bufPrint(&buffer, "{}", .{ i }) catch unreachable }, 0, 0);
    q.update(0);
    try testing.expectEqual(@as(usize, 19), q.displayed.items.len);
    try testing.expectEqual(@as(usize, 2), q.hidden());
    // With 20, all show.
    try testing.expect(q.close(1, .closed));
    q.update(0);
    try testing.expectEqual(@as(usize, 20), q.displayed.items.len);
    try testing.expectEqual(@as(usize, 0), q.hidden());
}

test "step 5: a critical notification takes the place of the last one" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    var buffer: [8]u8 = undefined;
    for (0..30) |i| _ = try q.notify(.{ .summary = std.fmt.bufPrint(&buffer, "{}", .{ i }) catch unreachable, .urgency = .low }, 0, 0);
    q.update(0);
    try testing.expectEqual(@as(usize, 19), q.displayed.items.len);
    const id = try q.notify(.{ .summary = "c", .urgency = .critical }, 1, 0);
    q.update(1);
    try testing.expectEqual(id, q.displayed.items[0].id);
    try testing.expectEqual(@as(usize, 19), q.displayed.items.len);
}

test "timeouts: strict, never for 0, the urgency default for -1" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    _ = try q.notify(.{ .summary = "b", .expire_timeout = 0 }, 0, 0);
    _ = try q.notify(.{ .summary = "c", .urgency = .low }, 0, 0);
    _ = try q.notify(.{ .summary = "d", .urgency = .critical }, 0, 0);
    q.update(0);
    try testing.expectEqual(@as(i64, 30_000), q.find(3).?.timeout);
    try testing.expectEqual(@as(i64, 0), q.find(4).?.timeout);
    try testing.expectEqual(@as(?i64, 1001), q.next_change(0));
    q.update(1000);
    try testing.expect(q.find(1).? == q.displayed.items[1]);
    q.update(1001);
    try expect_ids(&.{1}, q.history.items);
    try testing.expectEqual(Reason.expired, q.closed.items[0].reason);
    q.update(10_000_000);
    try expect_ids(&.{ 4, 2 }, q.displayed.items);
}

test "the pointer on a notification stops its timeout until it leaves" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    q.update(0);
    q.hover(1, 500);
    q.update(5000);
    try testing.expectEqual(@as(usize, 1), q.displayed.items.len);
    // No expiry while the pointer is on it.
    try testing.expect(q.next_change(5000).? >= 5000);
    // The halt from 500 to 6000: the timeout ends at 1000 + 5500.
    q.hover(null, 6000);
    try testing.expectEqual(@as(i64, 500), q.elapsed(q.find(1).?, 6000));
    q.update(6500);
    try testing.expectEqual(@as(usize, 1), q.displayed.items.len);
    q.update(6501);
    try testing.expectEqual(@as(usize, 0), q.displayed.items.len);
}

test "the pointer on one notification halts the timeouts of all" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    _ = try q.notify(.{ .summary = "b", .expire_timeout = 2000 }, 0, 0);
    q.update(0);
    q.hover(1, 500);
    // A notification that shows during the halt.
    _ = try q.notify(.{ .summary = "c", .expire_timeout = 1000 }, 3000, 0);
    q.update(3000);
    // The pointer goes from one notification to another: still halted.
    q.hover(2, 4000);
    q.update(9000);
    try testing.expectEqual(@as(usize, 3), q.displayed.items.len);
    // No timer for an expiry: only the age text, after 60 s.
    try testing.expectEqual(@as(?i64, 60_000), q.next_change(9000));
    try testing.expectEqual(@as(i64, 500), q.elapsed(q.find(2).?, 9000));
    try testing.expectEqual(@as(i64, 0), q.elapsed(q.find(3).?, 9000));
    q.hover(null, 10_000);
    // a: 500 ms went, 500 stay. b: 500 went, 1500 stay. c: all 1000 stay.
    q.update(10_500);
    try testing.expectEqual(@as(usize, 3), q.displayed.items.len);
    q.update(10_501);
    try expect_ids(&.{ 2, 3 }, q.displayed.items);
    q.update(11_001);
    try expect_ids(&.{2}, q.displayed.items);
    q.update(11_501);
    try testing.expectEqual(@as(usize, 0), q.displayed.items.len);
}

test "Speed.at_place: full at the top of the column, 0 at the bottom of the screen" {
    try testing.expect(Speed.at_place(30, 30, 830).eql(.full));
    try testing.expect(Speed.at_place(430, 30, 830).eql(.{ .num = 1, .den = 2 }));
    try testing.expect(Speed.at_place(830, 30, 830).eql(.{ .num = 0, .den = 1 }));
    // Below the screen: 0. Above the column (it does not occur): full.
    try testing.expect(Speed.at_place(2000, 30, 830).eql(.{ .num = 0, .den = 1 }));
    try testing.expect(Speed.at_place(0, 30, 830).eql(.full));
    // A screen with no space below the column.
    try testing.expect(Speed.at_place(40, 30, 30).eql(.full));
}

test "the speed of the place: a timeout goes slower lower on the screen" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    _ = try q.notify(.{ .summary = "b", .expire_timeout = 1000 }, 0, 0);
    q.update(0);
    const a = q.find(1).?;
    const b = q.find(2).?;
    // a at the top: full. b in the middle of the column: half.
    try testing.expect(!q.set_speed(a, Speed.at_place(0, 0, 800), 0));
    try testing.expect(q.set_speed(b, Speed.at_place(400, 0, 800), 0));
    try testing.expectEqual(@as(?i64, 1001), q.next_change(0));
    try testing.expectEqual(@as(i64, 300), q.elapsed(b, 600));
    q.update(1001);
    try expect_ids(&.{2}, q.displayed.items);
    // b moves to the top at 1001: 500 went, the 500 that stay go at full
    // speed.
    try testing.expect(q.set_speed(b, Speed.at_place(0, 0, 800), 1001));
    try testing.expectEqual(@as(i64, 500), q.elapsed(b, 1001));
    try testing.expectEqual(@as(?i64, 1502), q.next_change(1001));
    q.update(1501);
    try testing.expectEqual(@as(usize, 1), q.displayed.items.len);
    q.update(1502);
    try testing.expectEqual(@as(usize, 0), q.displayed.items.len);
}

test "the speed of the place: a notification below the screen does not expire" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    _ = try q.notify(.{ .summary = "b", .expire_timeout = 1000 }, 0, 0);
    q.update(0);
    const b = q.find(2).?;
    _ = q.set_speed(b, Speed.at_place(900, 0, 800), 0);
    q.update(1001);
    try expect_ids(&.{2}, q.displayed.items);
    // Only the age text wakes kwm: b has no expiry.
    try testing.expectEqual(@as(?i64, 60_000), q.next_change(1001));
    try testing.expectEqual(@as(?i64, null), q.time_of(b, 1));
    q.update(50_000);
    try testing.expectEqual(@as(i64, 0), q.elapsed(b, 50_000));
    // It moves up: all its timeout stays.
    _ = q.set_speed(b, .full, 50_000);
    q.update(51_000);
    try expect_ids(&.{2}, q.displayed.items);
    q.update(51_001);
    try testing.expectEqual(@as(usize, 0), q.displayed.items.len);
}

test "the speed of the place: a change of speed during a halt" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    q.update(0);
    const a = q.find(1).?;
    _ = q.set_speed(a, .{ .num = 1, .den = 2 }, 0);
    q.hover(1, 400);
    // 200 went before the halt; the halt keeps it.
    try testing.expect(q.set_speed(a, .full, 1000));
    try testing.expectEqual(@as(i64, 200), q.elapsed(a, 3000));
    try testing.expectEqual(@as(?i64, null), q.time_of(a, 1001));
    q.hover(null, 3000);
    // 800 stay, at full speed.
    try testing.expectEqual(@as(?i64, 3801), q.next_change(3000));
    q.update(3800);
    try testing.expectEqual(@as(usize, 1), q.displayed.items.len);
    q.update(3801);
    try testing.expectEqual(@as(usize, 0), q.displayed.items.len);
}

test "a replace keeps the pointer on the notification: no expiry" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    q.update(0);
    q.hover(1, 500);
    try testing.expectEqual(@as(u32, 1), try q.notify(.{ .summary = "b", .replaces_id = 1, .expire_timeout = 1000 }, 600, 0));
    q.update(5000);
    try testing.expectEqual(@as(usize, 1), q.displayed.items.len);
    try testing.expect(q.find(1).?.seen);
    q.hover(null, 6000);
    q.update(7001);
    try testing.expectEqual(@as(usize, 0), q.displayed.items.len);
}

test "a closed notification is not below the pointer when it shows again" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .expire_timeout = 1000 }, 0, 0);
    q.update(0);
    q.hover(1, 10);
    try testing.expect(q.close(1, .dismissed));
    try testing.expect(q.hovered == null);
    // The next update ends the halt.
    q.update(20);
    try testing.expectEqual(@as(?i64, null), q.halted_at);
}

test "D-4: the pause holds all, the sound plays once" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a" }, 0, 0);
    q.update(0);
    try testing.expectEqualSlices(u32, &.{1}, q.sounds.items);
    q.set_paused(true);
    q.update(1);
    _ = try q.notify(.{ .summary = "b" }, 2, 0);
    q.update(2);
    try testing.expectEqual(@as(usize, 0), q.displayed.items.len);
    try testing.expectEqual(@as(usize, 2), q.waiting.items.len);
    q.set_paused(false);
    q.update(3);
    try expect_ids(&.{ 1, 2 }, q.displayed.items);
    // The new one sounds when it shows; the first one does not again.
    try testing.expectEqualSlices(u32, &.{ 1, 2 }, q.sounds.items);
    try testing.expectEqual(@as(i64, 3), q.displayed.items[0].mark);
}

test "history: 20 entries, show again without expiry and without a signal" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    var buffer: [8]u8 = undefined;
    for (0..25) |i| {
        const id = try q.notify(.{ .summary = std.fmt.bufPrint(&buffer, "{}", .{ i }) catch unreachable, .sender = ":1.9" }, 0, 0);
        q.update(0);
        try testing.expect(q.close(id, .dismissed));
    }
    try testing.expectEqual(@as(usize, 20), q.history.items.len);
    try testing.expectEqual(@as(u32, 6), q.history.items[0].id);
    try testing.expectEqual(@as(usize, 25), q.closed.items.len);
    try testing.expect(q.show_last());
    q.update(1);
    try expect_ids(&.{25}, q.displayed.items);
    try testing.expectEqual(@as(i64, 0), q.displayed.items[0].timeout);
    try testing.expect(q.close_top());
    try testing.expectEqual(@as(usize, 25), q.closed.items.len);
    try testing.expect(q.show(10));
    try testing.expect(q.remove(11));
    try testing.expect(!q.remove(11));
    try testing.expectEqual(@as(u32, 18), q.clear_history());
}

test "close all closes the displayed notifications only" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a" }, 0, 0);
    q.update(0);
    q.set_paused(true);
    _ = try q.notify(.{ .summary = "b" }, 0, 0);
    q.set_paused(false);
    // b waits until the next update.
    q.close_all();
    try expect_ids(&.{1}, q.history.items);
    try expect_ids(&.{2}, q.waiting.items);
}

test "the pointer on a notification marks it seen, also after it leaves" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .urgency = .critical }, 0, 0);
    _ = try q.notify(.{ .summary = "b", .urgency = .critical }, 0, 0);
    q.update(0);
    try testing.expect(!q.find(1).?.seen and !q.find(2).?.seen);
    q.hover(1, 10);
    q.hover(null, 20);
    try testing.expect(q.find(1).?.seen);
    try testing.expect(q.hovered == null);
    try testing.expect(!q.find(2).?.seen);
}

test "a click closes in the next update" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a" }, 0, 0);
    q.update(0);
    q.mark_closing(1, .dismissed);
    try testing.expectEqual(@as(usize, 1), q.displayed.items.len);
    q.update(1);
    try testing.expectEqual(Reason.dismissed, q.closed.items[0].reason);
}

test "the action of a notification" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .actions = &.{ .{ .key = "x", .label = "X" }, .{ .key = "default", .label = "D" } } }, 0, 0);
    _ = try q.notify(.{ .summary = "b", .actions = &.{.{ .key = "only", .label = "O" }} }, 0, 0);
    _ = try q.notify(.{ .summary = "c", .actions = &.{ .{ .key = "1", .label = "1" }, .{ .key = "2", .label = "2" } } }, 0, 0);
    _ = try q.notify(.{ .summary = "d", .body = "see https://a.example" }, 0, 0);
    _ = try q.notify(.{ .summary = "e", .body = "<a href=\"https://b.example\">b</a> https://c.example" }, 0, 0);
    _ = try q.notify(.{ .summary = "f" }, 0, 0);
    try testing.expectEqualStrings("default", q.find(1).?.actions[1].key);
    try testing.expectEqualStrings("default", choice(q.find(1).?).invoke);
    try testing.expectEqualStrings("only", choice(q.find(2).?).invoke);
    try testing.expect(choice(q.find(3).?) == .menu);
    try testing.expectEqualStrings("https://a.example", choice(q.find(4).?).open);
    try testing.expect(choice(q.find(5).?) == .menu);
    try testing.expectEqual(@as(usize, 2), menu_len(q.find(5).?));
    try testing.expectEqualStrings("https://c.example", menu_row(q.find(5).?, 1).?.url.url);
    try testing.expect(choice(q.find(6).?) == .none);
    // After NotificationClosed the actions are gone.
    q.update(0);
    _ = q.close(2, .dismissed);
    try testing.expect(choice(q.find(2).?) == .none);
}

test "the buttons: the actions other than default; the body gives default" {
    var q: Queue = .init(testing.allocator);
    defer q.deinit();
    _ = try q.notify(.{ .summary = "a", .actions = &.{ .{ .key = "x", .label = "X" }, .{ .key = "default", .label = "D" } } }, 0, 0);
    _ = try q.notify(.{ .summary = "b", .actions = &.{.{ .key = "only", .label = "O" }} }, 0, 0);
    _ = try q.notify(.{ .summary = "c", .body = "https://a.example", .actions = &.{ .{ .key = "1", .label = "1" }, .{ .key = "2", .label = "2" } } }, 0, 0);
    _ = try q.notify(.{ .summary = "d", .actions = &.{.{ .key = "default", .label = "D" }} }, 0, 0);
    try testing.expectEqual(@as(usize, 1), button_count(q.find(1).?));
    try testing.expectEqualStrings("default", click_choice(q.find(1).?).invoke);
    // One action: a button, and the body does nothing but close.
    try testing.expectEqual(@as(usize, 1), button_count(q.find(2).?));
    try testing.expect(click_choice(q.find(2).?) == .none);
    try testing.expectEqualStrings("only", choice(q.find(2).?).invoke);
    // Two actions and a URL: the body opens the URL, not the menu.
    try testing.expectEqual(@as(usize, 2), button_count(q.find(3).?));
    try testing.expectEqualStrings("https://a.example", click_choice(q.find(3).?).open);
    // Only the action default: no buttons.
    try testing.expectEqual(@as(usize, 0), button_count(q.find(4).?));
    try testing.expectEqualStrings("default", click_choice(q.find(4).?).invoke);
    // After NotificationClosed the buttons are gone.
    q.update(0);
    _ = q.close(2, .dismissed);
    try testing.expectEqual(@as(usize, 0), button_count(q.find(2).?));
}

test "a raw image is checked" {
    const data: [16]u8 = @splat(0);
    try testing.expect((Image{ .width = 2, .height = 2, .rowstride = 8, .has_alpha = true, .channels = 4, .data = &data }).valid());
    try testing.expect(!(Image{ .width = 3, .height = 2, .rowstride = 12, .has_alpha = true, .channels = 4, .data = &data }).valid());
    try testing.expect(!(Image{ .width = 2, .height = 2, .rowstride = 8, .has_alpha = true, .channels = 3, .data = &data }).valid());
}
