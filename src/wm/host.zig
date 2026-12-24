//! A host window: the window of a cgroup (a sandbox) in the layout, with a
//! tab for each window of the cgroup in it. The tiled windows of a sandbox
//! on the same tags of an output share one; only the active tab shows, in
//! the place of the host window, and its title bar (or the bar, for a window
//! without title bar) shows the tag of the sandbox and the tabs. A window
//! that is alone in its host window has one tab. tabs.zig has the rules
//! (which windows share a host window, the active tab after a change), and
//! tab_bar.zig the look.
//!
//! The windows of a host window are next to each other in the list of
//! windows of kwm: the layouts skip the hidden tabs (`is_visible_in` of
//! window.zig), thus the host window takes one place, the place of its
//! active tab. All the tabs keep the geometry of that place, so a tab shows
//! at once when it becomes active.

const Self = @This();

const std = @import("std");
const log = std.log.scoped(.host);

const tabs_zig = @import("lib").tabs;
const tab_row = @import("lib").tabs.tab_row;
const Context = @import("context.zig");
const Window = @import("window.zig");

const ctx = Context.get();


/// The cgroup: the name of the sandbox.
key: []const u8,
tabs: tabs_zig.Tabs(*Window) = .{},


/// A host window of the cgroup `key`, without tabs yet.
pub fn create(key: []const u8) !*Self {
    const host = try ctx.gpa.create(Self);
    errdefer ctx.gpa.destroy(host);
    host.* = .{ .key = try ctx.gpa.dupe(u8, key) };
    errdefer ctx.gpa.free(host.key);
    try ctx.hosts.append(ctx.gpa, host);
    log.debug("<{*}> created for {s}", .{ host, key });
    return host;
}


fn destroy(self: *Self) void {
    log.debug("<{*}> destroyed", .{ self });
    std.debug.assert(self.tabs.len() == 0);
    for (ctx.hosts.items, 0..) |host, i| {
        if (host == self) {
            _ = ctx.hosts.swapRemove(i);
            break;
        }
    }
    self.tabs.deinit(ctx.gpa);
    ctx.gpa.free(self.key);
    ctx.gpa.destroy(self);
}


/// The tab that shows. null: no tabs (the host window goes).
pub fn active_window(self: *const Self) ?*Window {
    return self.tabs.active_item();
}


pub fn index_of(self: *const Self, window: *Window) ?usize {
    return self.tabs.index_of(window);
}


pub fn windows(self: *const Self) []const *Window {
    return self.tabs.items.items;
}


/// The tabs for tab_row.draw: the title and the app_id of each window, in
/// memory of `gpa`. The caller frees the slice.
pub fn tabs_of(self: *const Self, gpa: std.mem.Allocator) ![]tab_row.Tab {
    const list = self.windows();
    const tabs = try gpa.alloc(tab_row.Tab, list.len);
    for (list, tabs) |window, *tab| tab.* = .{ .title = window.title orelse "", .app_id = window.app_id };
    return tabs;
}


/// `window` becomes a tab of this host window at `index` (null: after the
/// active tab), and the active tab: it leaves its host window of before,
/// takes the place of this host window, and goes next to the active tab in
/// the list of windows.
pub fn add(self: *Self, window: *Window, index: ?usize) void {
    if (window.host == self) return;
    if (window.host) |old| _ = old.remove(window);

    const previous = self.active_window();
    const at = index orelse (if (self.tabs.len() == 0) 0 else self.tabs.active + 1);
    self.tabs.insert(ctx.gpa, window, at) catch |err| {
        log.err("<{*}> add {*} failed: {}", .{ self, window, err });
        return;
    };
    window.host = self;
    log.debug("<{*}> {*} joins as tab {} of {}", .{ self, window, self.tabs.active, self.tabs.len() });

    if (previous) |p| {
        // The tabs of a host window are on the same tags: a dropped tab
        // takes the tags of the host window.
        window.tag = p.tag;
        self.take_place(window, p);
        window.link.remove();
        p.link.insert(&window.link);
    }
    ctx.manage_dirty(@src());
}


/// `window` leaves this host window. Returns the tab that shows now; null:
/// no tab, the host window goes.
pub fn remove(self: *Self, window: *Window) ?*Window {
    const index = self.index_of(window) orelse return self.active_window();
    const was_active = index == self.tabs.active;
    _ = self.tabs.remove(index);
    window.host = null;
    log.debug("<{*}> {*} leaves, {} tabs", .{ self, window, self.tabs.len() });
    const next = self.active_window() orelse {
        self.destroy();
        return null;
    };
    // The next tab shows in the place of the one that left.
    if (was_active) self.take_place(next, window);
    ctx.manage_dirty(@src());
    return next;
}


/// `window` is the tab that shows. The window that showed before hides, and
/// `window` takes its place in the layout: its geometry, and its place in
/// the list of windows.
pub fn activate(self: *Self, window: *Window) void {
    const index = self.index_of(window) orelse return;
    if (index == self.tabs.active) return;
    const previous = self.active_window().?;
    self.tabs.activate(index);
    log.debug("<{*}> tab {} ({*}) shows", .{ self, index, window });
    self.take_place(window, previous);
    window.link.remove();
    previous.link.insert(&window.link);
    ctx.manage_dirty(@src());
}


/// The tab `window` goes to the gap `index` between the tabs (a drag along
/// the tab bar). It becomes the active tab.
pub fn move(self: *Self, window: *Window, index: usize) void {
    const from = self.index_of(window) orelse return;
    const was = self.tabs.active;
    const to = self.tabs.move(from, index);
    if (to != from or was != self.tabs.active) ctx.manage_dirty(@src());
}


/// The tab `steps` after the active one, around the end.
pub fn step(self: *const Self, steps: i32) *Window {
    return self.tabs.items.items[self.tabs.step(steps)];
}


/// `window` takes the geometry of `from`: the place of the host window.
fn take_place(self: *Self, window: *Window, from: *Window) void {
    _ = self;
    if (window == from) return;
    window.unbound_move(from.x, from.y);
    window.unbound_resize(from.width, from.height);
    window.geometry_undefined = from.geometry_undefined;
}


/// The hidden tabs keep the geometry of the active tab, so a tab shows at
/// its size at once. Call it in a manage sequence, after the layout.
pub fn sync_geometry(self: *Self) void {
    const active = self.active_window() orelse return;
    for (self.windows()) |window| self.take_place(window, active);
}


/// The host window of the sandbox `key` that `window` joins: the one that
/// had the focus last among the host windows of `key` on the output of
/// `window`, with the tags of `window` (a window rule can give a new window
/// other tags: it keeps them, in a host window of its own), with its
/// floating state (a host window is tiled or floating with all its tabs),
/// and visible. null: no such host window.
pub fn find_for(window: *Window, key: []const u8) ?*Self {
    const output = window.output orelse return null;
    var it = ctx.focus_stack.safeIterator(.forward);
    while (it.next()) |w| {
        if (w == window) continue;
        const host = w.host orelse continue;
        if (!tabs_zig.can_merge(host.key, key)) continue;
        if (w.output != output or w.tag != window.tag or w.floating != window.floating or !w.is_visible_in(output)) continue;
        return host;
    }
    return null;
}


/// The host window with its tab bar under the pointer at (`x`, `y`) in the
/// coordinates of the compositor, for a drop of the window `window` (a tab
/// that the pointer took out, or a window that it moves; it floats while
/// it moves, and takes the floating state of the host window as a tab): a
/// host window of the same cgroup, tiled or floating, not the one of
/// `window`. The tab bar is the title bar of its active tab. Returns the
/// host window and the gap of the drop. null: no tab bar there, or another
/// cgroup.
pub fn drop_target(window: *Window, x: i32, y: i32) ?struct { host: *Self, index: usize } {
    const key = window.host_key() orelse return null;
    for (ctx.hosts.items) |host| {
        if (host == window.host) continue;
        const active = host.active_window() orelse continue;
        const output = active.output orelse continue;
        if (!active.is_visible_in(output)) continue;
        if (!tabs_zig.can_merge(host.key, key)) continue;
        const index = active.tab_drop_index(x, y) orelse continue;
        return .{ .host = host, .index = index };
    }
    return null;
}
