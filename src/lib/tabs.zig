//! The tabs of the host windows, without Wayland objects: which windows share
//! a host window, which tab is active, and what a new tab, a close, a drag
//! and a drop change. host.zig keeps a `Tabs(*Window)` for each host window
//! of kwm and applies the rules below; proofs/host-tabs/ is a model of this
//! file. `zig build test` runs the tests below and those of tabs/.
//!
//! A host window is the window of a cgroup: the windows of one sandbox on
//! the same tags of an output share it, as the tabs of a browser; only the
//! active tab shows, in the place of the host window. The windows of the
//! host (in no sandbox slice, with no security context) share host windows
//! the same way, with the key `host_key`, apart from every sandbox (HW1). A
//! host window is tiled or floating with all its tabs (a floating window
//! keeps the tab bar and its drops). A window with its own decorations and
//! a window with a sandbox warning are not in a host window (a fullscreen
//! tab stays one: river shows it above everything). A new window joins the host window of
//! its sandbox that had the focus last, with its floating state; a window
//! that the user takes out of a host window (a drag, tab_detach, or a change
//! of its floating state) gets a host window of its own, and joins another
//! one only by a drop on its tab bar, or with tab_attach. A host window that
//! the pointer moves by its tag or by the empty part of its tab bar moves
//! with all its tabs (HW21), and all of them join the host window of a drop
//! (HW22). A middle click on a tab closes the window of the tab (HW24).

const std = @import("std");
const testing = std.testing;
const mem = std.mem;

const Button = @import("types.zig").Button;
const sandbox = @import("sandbox.zig");

/// The geometry and the pixels of the tab bar, and its row of tabs.
pub const tab_bar = @import("tabs/tab_bar.zig");
pub const tab_row = @import("tabs/tab_row.zig");
pub const split_tree = @import("tabs/split_tree.zig");


/// The values of a window that decide if it is in a host window.
pub const Candidate = struct {
    /// Server side decorations: kwm draws its title bar.
    ssd: bool,
    /// The window is in a sandbox (not on the host), and the cgroup and the
    /// security context agree.
    sandbox: bool,
    /// The window runs on the host: its cgroup is in no sandbox slice, and
    /// it has no security context (sandbox.verify). A window whose sandbox
    /// kwm has not read yet is neither.
    on_host: bool,
    warning: bool,
};


/// The key of the host windows of the windows of the host (HW1): the name
/// "host", which no sandbox has.
pub const host_key = sandbox.host_name;


/// True when the window is in a host window: as a tab of the host window of
/// its sandbox, or of the host, or alone in a host window of its own. Tiled
/// or floating.
pub fn hosted(c: Candidate) bool {
    return c.ssd and (c.sandbox or c.on_host) and !c.warning;
}


/// True when a tab can go from the host window with the key `from` into
/// the host window with the key `to`: the same cgroup (the name of the
/// sandbox, or `host_key`).
pub fn can_merge(from: []const u8, to: []const u8) bool {
    return mem.eql(u8, from, to);
}


/// The active tab after the removal of the tab `index` from a host window
/// of `len` tabs (before the removal), with the active tab `active`: the
/// tab before the removed one keeps its index, the next tab takes the place
/// of the removed active tab, and the last tab stays last. null: the host
/// window is empty.
pub fn active_after_removal(active: usize, index: usize, len: usize) ?usize {
    std.debug.assert(index < len and active < len);
    if (len == 1) return null;
    if (active < index) return active;
    if (active == index) return @min(index, len - 2);
    return active - 1;
}


/// The index of the tab `from` after a drop at the gap `to` (0 to `len`:
/// before the tab `to`, or after the last tab) in the same host window.
/// null: the tab stays where it is (the gap before or after it).
pub fn moved_index(from: usize, to: usize, len: usize) ?usize {
    std.debug.assert(from < len and to <= len);
    if (to == from or to == from + 1) return null;
    return if (to > from) to - 1 else to;
}


/// The active tab after the `len` tabs of a host window, with the active
/// tab `active`, join another host window at the gap `at` (a host window
/// dropped on a tab bar, HW22): the same tab, at its index in the target.
pub fn merged_active(at: usize, active: usize, len: usize) usize {
    std.debug.assert(active < len);
    return at + active;
}


/// The maximized state of two windows of a host window when `shown` takes
/// the place of `previous` as the window of the host window in the layout:
/// the focus of another tab or of another pane, or the active tab that
/// leaves (HW20). The host window keeps its state: `shown` takes the state
/// of `previous`, and `previous`, hidden or out of the host window now, is
/// not maximized. bind.py of proofs/host-tabs reads the line of the return.
pub const Maximized = struct { shown: bool, previous: bool };

pub fn maximize_moves(previous: bool) Maximized {
    return .{ .shown = previous, .previous = false };
}


/// The windows of a host window in the order of their raise, when the
/// window at `raised` of `items` (all its tabs, in the order of the panes)
/// is raised: the others in their order, then that window, so the host
/// window is one window in the stacking order and the raised one is on
/// top (HW17). A `raised` past the end leaves the order.
pub fn raise_order(comptime T: type, items: []T, raised: usize) void {
    if (raised >= items.len) return;
    const window = items[raised];
    mem.copyForwards(T, items[raised .. items.len - 1], items[raised + 1 ..]);
    items[items.len - 1] = window;
}


/// What a press of a pointer button on a tab bar does. Refer to
/// `MiddleClick`.
pub const Press = enum {
    /// The press acts at once: it shows the tab and can move it (HW9), or
    /// it moves the host window by the tag or the empty part (HW21).
    act,
    /// The middle button: the press waits for its release on the same tab
    /// (HW24); it starts no move and shows no tab.
    wait,
};


/// A middle click on a tab closes the window of the tab (HW24): a press
/// and a release of the middle button on the same tab, as the close button
/// of the active tab. The press starts no move and shows no tab; a release
/// on another tab, or off the tabs, closes nothing; a middle click on the
/// tag or on the empty part does nothing. The seat keeps one for its
/// pointer and gives it the presses and the releases on a tab bar: the
/// title bar of a host window, the row of a pane, or the rows in the bar.
/// `T` is the window.
pub fn MiddleClick(comptime T: type) type {
    return struct {
        const Self = @This();

        /// The tab under the press of the middle button. null: no middle
        /// press, or a press on the tag or on the empty part.
        pressed: ?T = null,

        /// `button` went down on a tab bar, on the tab `tab` (null: the tag
        /// or the empty part).
        pub fn press(self: *Self, button: Button, tab: ?T) Press {
            if (button != .middle) return .act;
            self.pressed = tab;
            return .wait;
        }

        /// `button` came up, on the tab `tab` (null: not on a tab). The
        /// window to close: the pressed tab, when the release is on it.
        /// null: nothing closes. A release of the middle button ends the
        /// press.
        pub fn release(self: *Self, button: Button, tab: ?T) ?T {
            if (button != .middle) return null;
            defer self.pressed = null;
            const pressed = self.pressed orelse return null;
            const released = tab orelse return null;
            return if (pressed == released) pressed else null;
        }

        /// The pointer left the tab bar: the press is over.
        pub fn cancel(self: *Self) void {
            self.pressed = null;
        }

        /// The tab `tab` closed: a press on it is over.
        pub fn forget(self: *Self, tab: T) void {
            if (self.pressed) |pressed| if (pressed == tab) {
                self.pressed = null;
            };
        }
    };
}


/// The tabs of a host window: the items in the order of the tabs, and the
/// active tab. `T` is the window.
pub fn Tabs(comptime T: type) type {
    return struct {
        const Self = @This();

        items: std.ArrayListUnmanaged(T) = .empty,
        active: usize = 0,

        pub fn deinit(self: *Self, gpa: mem.Allocator) void {
            self.items.deinit(gpa);
        }

        pub fn len(self: *const Self) usize {
            return self.items.items.len;
        }

        pub fn index_of(self: *const Self, item: T) ?usize {
            for (self.items.items, 0..) |t, i| if (t == item) return i;
            return null;
        }

        /// The active tab. null: no tabs.
        pub fn active_item(self: *const Self) ?T {
            if (self.items.items.len == 0) return null;
            return self.items.items[self.active];
        }

        /// A new tab at `index` (at most `len`). It becomes the active tab:
        /// a new window gets the focus, and a dropped tab shows.
        pub fn insert(self: *Self, gpa: mem.Allocator, item: T, index: usize) !void {
            try self.items.insert(gpa, @min(index, self.items.items.len), item);
            self.active = @min(index, self.items.items.len - 1);
        }

        /// The tab after the active one. Refer to `active_after_removal`.
        pub fn remove(self: *Self, index: usize) T {
            const next = active_after_removal(self.active, index, self.items.items.len);
            const item = self.items.orderedRemove(index);
            self.active = next orelse 0;
            return item;
        }

        /// The tab `from` goes to the gap `to`, and it becomes the active
        /// tab. Returns its index. Refer to `moved_index`.
        pub fn move(self: *Self, from: usize, to: usize) usize {
            const index = moved_index(from, to, self.items.items.len) orelse {
                self.active = from;
                return from;
            };
            const item = self.items.orderedRemove(from);
            self.items.insertAssumeCapacity(index, item);
            self.active = index;
            return index;
        }

        pub fn activate(self: *Self, index: usize) void {
            std.debug.assert(index < self.items.items.len);
            self.active = index;
        }

        /// The index of the tab `steps` after the active one, around the
        /// end. 0 steps: the active tab.
        pub fn step(self: *const Self, steps: i32) usize {
            const n: i32 = @intCast(self.items.items.len);
            std.debug.assert(n > 0);
            return @intCast(@mod(@as(i32, @intCast(self.active)) + steps, n));
        }

        /// The tabs `others` of another host window, with the active tab
        /// `active` among them, join at the gap `index` (at most `len`), in
        /// their order; that tab is the active tab (a host window dropped
        /// on the tab bar, HW22). Refer to `merged_active`.
        pub fn merge(self: *Self, gpa: mem.Allocator, others: []const T, active: usize, index: usize) !void {
            std.debug.assert(others.len > 0);
            const at = @min(index, self.items.items.len);
            try self.items.insertSlice(gpa, at, others);
            self.active = merged_active(at, active, others.len);
        }
    };
}


test "hosted: a window of a sandbox with server side decorations" {
    const window: Candidate = .{ .ssd = true, .sandbox = true, .on_host = false, .warning = false };
    try testing.expect(hosted(window));
    var w = window;
    w.ssd = false;
    try testing.expect(!hosted(w));
    w = window;
    w.sandbox = false;
    try testing.expect(!hosted(w));
    w = window;
    w.warning = true;
    try testing.expect(!hosted(w));
}

test "hosted: a window of the host, as a window of a sandbox" {
    const window: Candidate = .{ .ssd = true, .sandbox = false, .on_host = true, .warning = false };
    try testing.expect(hosted(window));
    var w = window;
    w.ssd = false;
    try testing.expect(!hosted(w));
    // The cgroup says the host and the security context a sandbox: a
    // warning (the candidate of window.zig then has on_host false too).
    w = window;
    w.warning = true;
    try testing.expect(!hosted(w));
    // kwm has not read the sandbox of the window yet.
    w = window;
    w.on_host = false;
    try testing.expect(!hosted(w));
}

test "can_merge: the same cgroup only; the host is apart from every sandbox" {
    try testing.expect(can_merge("code", "code"));
    try testing.expect(!can_merge("code", "web"));
    try testing.expect(!can_merge("code", ""));
    try testing.expect(can_merge(host_key, host_key));
    try testing.expect(!can_merge(host_key, "code"));
    try testing.expect(!can_merge("code", host_key));
}

test "active_after_removal: the tabs around the removed one" {
    // The active tab before the removed tab keeps its index.
    try testing.expectEqual(@as(?usize, 0), active_after_removal(0, 2, 3));
    // The removed tab was active: the next tab takes its place.
    try testing.expectEqual(@as(?usize, 1), active_after_removal(1, 1, 3));
    // The removed tab was the active last tab: the new last tab.
    try testing.expectEqual(@as(?usize, 1), active_after_removal(2, 2, 3));
    // The active tab after the removed tab moves one up.
    try testing.expectEqual(@as(?usize, 1), active_after_removal(2, 0, 3));
    // The only tab: the host window goes.
    try testing.expectEqual(@as(?usize, null), active_after_removal(0, 0, 1));
}

test "moved_index: a drop before or after the tab leaves it in place" {
    try testing.expectEqual(@as(?usize, null), moved_index(1, 1, 3));
    try testing.expectEqual(@as(?usize, null), moved_index(1, 2, 3));
    try testing.expectEqual(@as(?usize, 0), moved_index(1, 0, 3));
    try testing.expectEqual(@as(?usize, 2), moved_index(0, 3, 3));
    try testing.expectEqual(@as(?usize, 1), moved_index(0, 2, 3));
    try testing.expectEqual(@as(?usize, 0), moved_index(2, 0, 3));
}

test "Tabs: a new tab is active, a close gives the next tab" {
    var tabs: Tabs(u32) = .{};
    defer tabs.deinit(testing.allocator);
    try tabs.insert(testing.allocator, 10, 0);
    try tabs.insert(testing.allocator, 20, 1);
    try tabs.insert(testing.allocator, 30, 2);
    try testing.expectEqualSlices(u32, &.{ 10, 20, 30 }, tabs.items.items);
    try testing.expectEqual(@as(usize, 2), tabs.active);
    try testing.expectEqual(@as(?u32, 30), tabs.active_item());
    try testing.expectEqual(@as(?usize, 1), tabs.index_of(20));
    try testing.expectEqual(@as(?usize, null), tabs.index_of(40));

    // A new tab after the active one, as a new window of the sandbox.
    tabs.activate(0);
    try tabs.insert(testing.allocator, 15, tabs.active + 1);
    try testing.expectEqualSlices(u32, &.{ 10, 15, 20, 30 }, tabs.items.items);
    try testing.expectEqual(@as(?u32, 15), tabs.active_item());

    // The active tab closes: the next one shows.
    try testing.expectEqual(@as(u32, 15), tabs.remove(1));
    try testing.expectEqual(@as(?u32, 20), tabs.active_item());
    // A tab before the active one closes: the active tab stays.
    try testing.expectEqual(@as(u32, 10), tabs.remove(0));
    try testing.expectEqual(@as(?u32, 20), tabs.active_item());
    // The last active tab closes: the new last tab.
    tabs.activate(1);
    try testing.expectEqual(@as(u32, 30), tabs.remove(1));
    try testing.expectEqual(@as(?u32, 20), tabs.active_item());
    try testing.expectEqual(@as(u32, 20), tabs.remove(0));
    try testing.expectEqual(@as(?u32, null), tabs.active_item());
    try testing.expectEqual(@as(usize, 0), tabs.len());
}

test "Tabs: an index past the end inserts at the end" {
    var tabs: Tabs(u32) = .{};
    defer tabs.deinit(testing.allocator);
    try tabs.insert(testing.allocator, 1, 99);
    try tabs.insert(testing.allocator, 2, 99);
    try testing.expectEqualSlices(u32, &.{ 1, 2 }, tabs.items.items);
    try testing.expectEqual(@as(usize, 1), tabs.active);
}

test "Tabs: a move keeps the moved tab active" {
    var tabs: Tabs(u32) = .{};
    defer tabs.deinit(testing.allocator);
    for ([_]u32{ 1, 2, 3, 4 }, 0..) |item, i| try tabs.insert(testing.allocator, item, i);
    // The tab 0 to the gap after the last tab.
    try testing.expectEqual(@as(usize, 3), tabs.move(0, 4));
    try testing.expectEqualSlices(u32, &.{ 2, 3, 4, 1 }, tabs.items.items);
    try testing.expectEqual(@as(?u32, 1), tabs.active_item());
    // The tab 2 to the first gap.
    try testing.expectEqual(@as(usize, 0), tabs.move(2, 0));
    try testing.expectEqualSlices(u32, &.{ 4, 2, 3, 1 }, tabs.items.items);
    try testing.expectEqual(@as(?u32, 4), tabs.active_item());
    // The gap after the tab: no move, the tab is active.
    try testing.expectEqual(@as(usize, 1), tabs.move(1, 2));
    try testing.expectEqualSlices(u32, &.{ 4, 2, 3, 1 }, tabs.items.items);
    try testing.expectEqual(@as(?u32, 2), tabs.active_item());
}

test "merged_active: the active tab of the moved host window, at its index in the target" {
    try testing.expectEqual(@as(usize, 0), merged_active(0, 0, 1));
    try testing.expectEqual(@as(usize, 3), merged_active(2, 1, 3));
    try testing.expectEqual(@as(usize, 4), merged_active(2, 2, 3));
}

test "Tabs: a merge puts the tabs at the gap, in their order, with the active one active" {
    var tabs: Tabs(u32) = .{};
    defer tabs.deinit(testing.allocator);
    for ([_]u32{ 1, 2, 3 }, 0..) |item, i| try tabs.insert(testing.allocator, item, i);
    tabs.activate(0);
    // Two tabs at the gap 1, the second one active.
    try tabs.merge(testing.allocator, &.{ 10, 11 }, 1, 1);
    try testing.expectEqualSlices(u32, &.{ 1, 10, 11, 2, 3 }, tabs.items.items);
    try testing.expectEqual(@as(?u32, 11), tabs.active_item());
    // A gap past the end: at the end.
    try tabs.merge(testing.allocator, &.{20}, 0, 99);
    try testing.expectEqualSlices(u32, &.{ 1, 10, 11, 2, 3, 20 }, tabs.items.items);
    try testing.expectEqual(@as(?u32, 20), tabs.active_item());
    // The first gap.
    try tabs.merge(testing.allocator, &.{ 30, 31 }, 0, 0);
    try testing.expectEqualSlices(u32, &.{ 30, 31, 1, 10, 11, 2, 3, 20 }, tabs.items.items);
    try testing.expectEqual(@as(?u32, 30), tabs.active_item());
    // One tab merges as a drop of that tab (Tabs.insert).
    var one: Tabs(u32) = .{};
    defer one.deinit(testing.allocator);
    try one.insert(testing.allocator, 1, 0);
    try one.insert(testing.allocator, 2, 1);
    try one.merge(testing.allocator, &.{5}, 0, 1);
    var two: Tabs(u32) = .{};
    defer two.deinit(testing.allocator);
    try two.insert(testing.allocator, 1, 0);
    try two.insert(testing.allocator, 2, 1);
    try two.insert(testing.allocator, 5, 1);
    try testing.expectEqualSlices(u32, two.items.items, one.items.items);
    try testing.expectEqual(two.active, one.active);
}

test "MiddleClick: a press and a release of the middle button on the same tab close it (HW24)" {
    var click: MiddleClick(u8) = .{};
    try testing.expectEqual(Press.wait, click.press(.middle, 2));
    try testing.expectEqual(@as(?u8, 2), click.release(.middle, 2));
    // The click is over: a second release closes nothing.
    try testing.expectEqual(@as(?u8, null), click.release(.middle, 2));
    // The rule does not know the active tab: any tab closes.
    try testing.expectEqual(Press.wait, click.press(.middle, 0));
    try testing.expectEqual(@as(?u8, 0), click.release(.middle, 0));
}

test "MiddleClick: a release on another tab, or off the tabs, closes nothing (HW24)" {
    var click: MiddleClick(u8) = .{};
    try testing.expectEqual(Press.wait, click.press(.middle, 1));
    try testing.expectEqual(@as(?u8, null), click.release(.middle, 2));
    // The release ended the press.
    try testing.expectEqual(@as(?u8, null), click.release(.middle, 1));
    try testing.expectEqual(Press.wait, click.press(.middle, 1));
    try testing.expectEqual(@as(?u8, null), click.release(.middle, null));
}

test "MiddleClick: a middle press on the tag or on the empty part waits and closes nothing (HW24)" {
    var click: MiddleClick(u8) = .{};
    try testing.expectEqual(Press.wait, click.press(.middle, null));
    try testing.expectEqual(@as(?u8, null), click.release(.middle, null));
    try testing.expectEqual(Press.wait, click.press(.middle, null));
    try testing.expectEqual(@as(?u8, null), click.release(.middle, 0));
}

test "MiddleClick: the other buttons act at once and close nothing (HW9, HW21, HW24)" {
    var click: MiddleClick(u8) = .{};
    try testing.expectEqual(Press.act, click.press(.left, 1));
    try testing.expectEqual(@as(?u8, null), click.release(.left, 1));
    try testing.expectEqual(Press.act, click.press(.right, null));
    try testing.expectEqual(@as(?u8, null), click.release(.right, null));
    // A release of another button does not end a middle press.
    try testing.expectEqual(Press.wait, click.press(.middle, 1));
    try testing.expectEqual(@as(?u8, null), click.release(.left, 1));
    try testing.expectEqual(@as(?u8, 1), click.release(.middle, 1));
}

test "MiddleClick: the pointer leaves, or the pressed tab closes: the press is over (HW24)" {
    var click: MiddleClick(u8) = .{};
    _ = click.press(.middle, 1);
    click.cancel();
    try testing.expectEqual(@as(?u8, null), click.release(.middle, 1));
    // Another tab closes: the press stays.
    _ = click.press(.middle, 1);
    click.forget(2);
    try testing.expectEqual(@as(?u8, 1), click.release(.middle, 1));
    // The pressed tab closes.
    _ = click.press(.middle, 1);
    click.forget(1);
    try testing.expectEqual(@as(?u8, null), click.release(.middle, 1));
}

test "maximize_moves: the window in the layout takes the state of the host window (HW20)" {
    // A maximized host window stays maximized with the window that shows,
    // and the window that hides or leaves is not maximized.
    try testing.expectEqual(Maximized{ .shown = true, .previous = false }, maximize_moves(true));
    // A host window that is not maximized stays so.
    try testing.expectEqual(Maximized{ .shown = false, .previous = false }, maximize_moves(false));
}

test "raise_order: the raised window last, the others in their order (HW17)" {
    var items = [_]u8{ 'a', 'b', 'c', 'd' };
    raise_order(u8, &items, 1);
    try testing.expectEqualSlices(u8, "acdb", &items);
    raise_order(u8, &items, 3);
    try testing.expectEqualSlices(u8, "acdb", &items);
    raise_order(u8, &items, 0);
    try testing.expectEqualSlices(u8, "cdba", &items);
    raise_order(u8, &items, 4);
    try testing.expectEqualSlices(u8, "cdba", &items);
    var one = [_]u8{'a'};
    raise_order(u8, &one, 0);
    try testing.expectEqualSlices(u8, "a", &one);
}

test "Tabs: the steps around the end" {
    var tabs: Tabs(u32) = .{};
    defer tabs.deinit(testing.allocator);
    for ([_]u32{ 1, 2, 3 }, 0..) |item, i| try tabs.insert(testing.allocator, item, i);
    tabs.activate(2);
    try testing.expectEqual(@as(usize, 0), tabs.step(1));
    try testing.expectEqual(@as(usize, 1), tabs.step(-1));
    try testing.expectEqual(@as(usize, 2), tabs.step(0));
    try testing.expectEqual(@as(usize, 2), tabs.step(3));
    tabs.activate(0);
    try testing.expectEqual(@as(usize, 2), tabs.step(-1));
}


test {
    _ = tab_bar;
    _ = tab_row;
    _ = split_tree;
}
