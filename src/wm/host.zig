//! A host window: the window of a cgroup (a sandbox, or the host) in the
//! layout, with a tree of panes (FEATURES.md HW14): a pane holds tabs, one
//! for each window of the cgroup in it, and shows the client of its active
//! tab; a split holds two nodes side by side or one above the other. The
//! tiled windows of a sandbox on the same tags of an output share one host
//! window; the windows of the host too, apart from the sandboxes (HW1). A host
//! window starts with one pane: only the active tab shows, in the place of
//! the host window, and its title bar (or the bar, for a window without
//! title bar) shows the tag of the sandbox and the tabs. A window that is
//! alone in its host window has one tab. tabs.zig has the rules of the tabs
//! (which windows share a host window, the active tab after a change),
//! split_tree.zig the rules of the panes, and tab_bar.zig the look.
//!
//! The window of the host window in the layout is the active tab of the
//! focused pane (HW17): the layouts and the focus see that window, and its
//! geometry is the place of the host window. All the windows of the host
//! window keep that geometry, so a tab shows at once when it becomes
//! active. With more panes, the panes divide the place (HW15,
//! `layout_panes`): the active tab of each other pane shows in its pane
//! (`pane_rect` of window.zig, outside the layout), and a band between two
//! panes is a decoration of the window in the layout (decoration/band.zig).
//! The windows of a host window are next to each other in the list of
//! windows of kwm: the layouts skip the hidden tabs and the panes
//! (`is_visible_in` of window.zig), thus the host window takes one place.

const Self = @This();

const std = @import("std");
const log = std.log.scoped(.host);

const tabs_zig = @import("lib").tabs;
const activity_zig = @import("lib").activity;
const tab_row = @import("lib").tabs.tab_row;
const split_tree = @import("lib").tabs.split_tree;
const Context = @import("context.zig");
const Window = @import("window.zig");
const Band = @import("decoration/band.zig");
const Output = @import("output.zig");

const ctx = Context.get();

pub const Tree = split_tree.Tree(*Window);
pub const Pane = Tree.Pane;
pub const Node = Tree.Node;
pub const Rect = split_tree.Rect;
pub const Direction = split_tree.Direction;


/// The cgroup: the name of the sandbox, or tabs.host_key for the windows of
/// the host (HW1). Refer to Window.host_key.
key: []const u8,
/// The tree of panes (HW14). A new host window has one pane without tabs
/// until its first tab joins.
tree: *Node,
/// The focused pane (HW17): its active tab is the window of the host
/// window in the layout.
focused: *Pane,
/// The places of the panes and the bands between them, of the last
/// `layout_panes`, in the exclusive area of the output. One slot and no
/// band for a host window of one pane.
slots: std.ArrayListUnmanaged(Tree.Slot) = .empty,
bands: std.ArrayListUnmanaged(Tree.Band) = .empty,
/// The surfaces of the bands: decorations of `band_owner`, the window of
/// the host window in the layout at the last render. Refer to
/// decoration/band.zig.
band_surfaces: std.ArrayListUnmanaged(Band) = .empty,
band_owner: ?*Window = null,

/// The ids of the panes and the splits of all host windows: a pane id
/// names a pane in a drag without a pointer to it (a pane can go during
/// the drag). 0 is no pane.
var next_id: u32 = 1;

pub fn new_id() u32 {
    defer next_id += 1;
    return next_id;
}


/// A host window of the cgroup `key`, without tabs yet.
pub fn create(key: []const u8) !*Self {
    const host = try ctx.gpa.create(Self);
    errdefer ctx.gpa.destroy(host);
    const tree = try Tree.init(ctx.gpa, new_id(), &.{}, 0);
    errdefer Tree.deinit(ctx.gpa, tree);
    host.* = .{ .key = try ctx.gpa.dupe(u8, key), .tree = tree, .focused = tree.pane };
    errdefer ctx.gpa.free(host.key);
    try ctx.hosts.append(ctx.gpa, host);
    log.debug("<{*}> created for {s}", .{ host, key });
    return host;
}


fn destroy(self: *Self) void {
    log.debug("<{*}> destroyed", .{ self });
    std.debug.assert(Tree.tab_count(self.tree) == 0);
    for (ctx.hosts.items, 0..) |host, i| {
        if (host == self) {
            _ = ctx.hosts.swapRemove(i);
            break;
        }
    }
    self.remove_bands();
    self.band_surfaces.deinit(ctx.gpa);
    self.slots.deinit(ctx.gpa);
    self.bands.deinit(ctx.gpa);
    Tree.deinit(ctx.gpa, self.tree);
    ctx.gpa.free(self.key);
    ctx.gpa.destroy(self);
}


/// The window of the host window in the layout: the active tab of the
/// focused pane. null: no tabs (the host window goes).
pub fn active_window(self: *const Self) ?*Window {
    return self.focused.active_tab();
}


/// The pane of `window`. null: `window` is not in this host window.
pub fn pane_of(self: *const Self, window: *Window) ?*Pane {
    return Tree.pane_of(self.tree, window);
}


/// The active tab of the pane of `window`: the window that shows in that
/// pane. null: `window` is not in this host window.
pub fn pane_active(self: *const Self, window: *Window) ?*Window {
    const pane = self.pane_of(window) orelse return null;
    return pane.active_tab();
}


/// The index of `window` among the tabs of its pane.
pub fn index_of(self: *const Self, window: *Window) ?usize {
    const pane = self.pane_of(window) orelse return null;
    return pane.tabs.index_of(window);
}


/// The tabs under the pointer: on the tab bar of a host window
/// (title_bar.zig), or on a row of the panes in the title area of the bar
/// (bar.zig). The seat gives them to the middle click of tabs.zig (HW24).
pub const TabHit = struct {
    /// The window of the tab under the pointer. null: the tag, or the
    /// empty part of the tab bar.
    tab: ?*Window,
};


/// The tabs of `pane`.
pub fn windows_of(pane: *const Pane) []const *Window {
    return pane.tabs.items.items;
}


/// All the windows of the host window, pane by pane from the left or the
/// top, in memory of `gpa`. The caller frees the slice.
pub fn all_windows(self: *const Self, gpa: std.mem.Allocator) ![]*Window {
    var out: std.ArrayListUnmanaged(*Window) = .empty;
    errdefer out.deinit(gpa);
    var panes: std.ArrayListUnmanaged(*Pane) = .empty;
    defer panes.deinit(gpa);
    try Tree.leaves(self.tree, &panes, gpa);
    for (panes.items) |pane| try out.appendSlice(gpa, pane.tabs.items.items);
    return out.toOwnedSlice(gpa);
}


pub fn pane_count(self: *const Self) usize {
    return Tree.pane_count(self.tree);
}


pub fn tab_count(self: *const Self) usize {
    return Tree.tab_count(self.tree);
}


/// The tabs of `pane` for tab_row.draw: the title and the app_id of each
/// window, in memory of `gpa`. The caller frees the slice.
pub fn tabs_of(pane: *const Pane, gpa: std.mem.Allocator) ![]tab_row.Tab {
    const list = windows_of(pane);
    const tabs = try gpa.alloc(tab_row.Tab, list.len);
    for (list, tabs) |window, *tab| tab.* = .{
        .title = window.title orelse "",
        .app_id = window.app_id,
        // The spinner and the blink (AC8, AC9).
        .busy = activity_zig.busy(window.activity),
        .activity = window.activity.activity,
    };
    return tabs;
}


/// The pane with the id `id`. null: no such pane here.
pub fn find_pane(self: *const Self, id: u32) ?*Pane {
    return Tree.find_pane(self.tree, id);
}


/// `window` becomes a tab of the focused pane at `index` (null: after the
/// active tab), and the active tab. Refer to `add_to`.
pub fn add(self: *Self, window: *Window, index: ?usize) void {
    self.add_to(self.focused, window, index);
}


/// `window` becomes a tab of `pane` at `index` (null: after the active
/// tab), the active tab of the pane, and the pane the focused one: it
/// leaves its host window of before, takes the place of this host window,
/// and goes next to the window in the layout in the list of windows
/// (HW4, HW18).
pub fn add_to(self: *Self, pane: *Pane, window: *Window, index: ?usize) void {
    if (window.host == self) return;
    if (window.host) |old| _ = old.remove(window);

    const previous = self.active_window();
    const at = index orelse (if (pane.tabs.len() == 0) 0 else pane.tabs.active + 1);
    pane.tabs.insert(ctx.gpa, window, at) catch |err| {
        log.err("<{*}> add {*} failed: {}", .{ self, window, err });
        return;
    };
    window.host = self;
    self.focused = pane;
    log.debug("<{*}> {*} joins as tab {} of {} (pane {})", .{ self, window, pane.tabs.active, pane.tabs.len(), pane.id });

    if (previous) |p| self.become_active(window, p);
    ctx.manage_dirty(@src());
}


/// `window` is the window of the host window in the layout now, in the
/// place of `previous`: it takes the tags of the host window and the
/// geometry of the place, and goes next to `previous` in the list of
/// windows. `previous` hides, or shows in its pane.
fn become_active(self: *Self, window: *Window, previous: *Window) void {
    if (window == previous) return;
    // The tabs of a host window are on the same tags: a dropped tab takes
    // the tags of the host window.
    window.tag = previous.tag;
    self.take_place(window, previous);
    take_maximize(window, previous);
    window.link.remove();
    previous.link.insert(&window.link);
}


/// `window` leaves this host window. The next tab of its pane shows; a
/// pane without tabs goes, and its sibling takes the place of their split
/// (HW19). Returns the window of the host window in the layout now; null:
/// no tab, the host window goes.
pub fn remove(self: *Self, window: *Window) ?*Window {
    const pane = self.pane_of(window) orelse return self.active_window();
    const index = pane.tabs.index_of(window).?;
    const was_active = self.active_window() == window;
    _ = pane.tabs.remove(index);
    window.host = null;
    window.pane_rect = null;
    log.debug("<{*}> {*} leaves, {} tabs in pane {}", .{ self, window, pane.tabs.len(), pane.id });
    if (pane.tabs.len() == 0) {
        // The sibling of the pane takes its place; the focus goes to the
        // first pane of the sibling when the pane had it. The pane goes
        // with the removal: its id is read before. The pane that gets the
        // focus is read before too: Tree.remove destroys the node of the
        // sibling when its content takes the place of the split (the panes
        // keep their pointers, the nodes do not).
        const pane_id = pane.id;
        const next_focus: ?*Pane = if (Tree.sibling(self.tree, pane_id)) |s| Tree.first_pane(s) else null;
        const focused_goes = self.focused == pane;
        if (!Tree.remove(ctx.gpa, self.tree, pane_id)) {
            self.destroy();
            return null;
        }
        log.debug("<{*}> pane {} goes, {} panes", .{ self, pane_id, self.pane_count() });
        if (focused_goes) self.focused = next_focus orelse Tree.first_pane(self.tree);
    }
    const next = self.active_window() orelse {
        self.destroy();
        return null;
    };
    // The next window in the layout shows in the place of the one that
    // left.
    if (was_active) {
        self.take_place(next, window);
        // The host window stays maximized with the next tab (HW20). The
        // window that leaves keeps its state here: it can be a window that
        // closes; Window.leave_host ends the state of a window that stays.
        next.toggle_maximize(tabs_zig.maximize_moves(window.maximize).shown);
    }
    ctx.manage_dirty(@src());
    return next;
}


/// The maximized state of the host window goes with its window in the
/// layout, from `previous` to `window` (HW20): the focus of another tab or
/// pane keeps the host window maximized, and the hidden tab is not
/// maximized. Refer to tabs.maximize_moves.
fn take_maximize(window: *Window, previous: *Window) void {
    const state = tabs_zig.maximize_moves(previous.maximize);
    previous.toggle_maximize(state.previous);
    window.toggle_maximize(state.shown);
}


/// `window` is the tab that shows: the active tab of its pane, and its
/// pane the focused one (HW17). The window that was in the layout before
/// hides or shows in its pane, and `window` takes its place in the layout:
/// its geometry, and its place in the list of windows.
pub fn activate(self: *Self, window: *Window) void {
    const pane = self.pane_of(window) orelse return;
    const index = pane.tabs.index_of(window).?;
    const previous = self.active_window();
    if (index == pane.tabs.active and self.focused == pane) return;
    pane.tabs.activate(index);
    self.focused = pane;
    log.debug("<{*}> tab {} ({*}) of pane {} shows", .{ self, index, window, pane.id });
    if (previous) |p| self.become_active(window, p);
    ctx.manage_dirty(@src());
}


/// The tab `window` goes to the gap `index` between the tabs of its pane
/// (a drag along the tab bar). It becomes the active tab.
pub fn move(self: *Self, window: *Window, index: usize) void {
    const pane = self.pane_of(window) orelse return;
    const from = pane.tabs.index_of(window).?;
    const was = pane.tabs.active;
    const to = pane.tabs.move(from, index);
    if (to != from or was != pane.tabs.active) ctx.manage_dirty(@src());
}


/// The host window takes the tags `tag` with all its tabs (HW23): each tab
/// takes them in its place, so the tabs, the panes and the active tabs stay.
pub fn set_tag(self: *Self, tag: u32) void {
    const ws = self.all_windows(ctx.gpa) catch |err| {
        log.err("<{*}> set tag: {}", .{ self, err });
        return;
    };
    defer ctx.gpa.free(ws);
    log.debug("<{*}> set tag: {b} for {} tabs", .{ self, tag, ws.len });
    for (ws) |w| w.set_own_tag(tag);
}


/// The host window goes to `output` with all its tabs (HW23).
pub fn set_output(self: *Self, output: ?*Output, clear_former: bool) void {
    const ws = self.all_windows(ctx.gpa) catch |err| {
        log.err("<{*}> set output: {}", .{ self, err });
        return;
    };
    defer ctx.gpa.free(ws);
    log.debug("<{*}> set output to {*} for {} tabs", .{ self, output, ws.len });
    for (ws) |w| w.set_own_output(output, clear_former);
}


/// The tab `steps` after the active one of the focused pane, around the
/// end.
pub fn step(self: *const Self, steps: i32) *Window {
    return self.focused.tabs.items.items[self.focused.tabs.step(steps)];
}


/// The active tab of the pane after the focused pane (`forward`), or before
/// it, in the order of the panes (focus_iter with panes, HW25). null: the
/// focused pane is the last pane forward, or the first pane backward.
pub fn pane_step(self: *const Self, forward: bool) ?*Window {
    const index = Tree.pane_index(self.tree, self.focused) orelse return null;
    const next = split_tree.pane_step(index, self.pane_count(), forward) orelse return null;
    return Tree.pane_at(self.tree, next).active_tab();
}


/// The active tab of the pane that focus_iter with panes focuses when it
/// comes into this host window (HW25): the first pane forward, the last
/// pane backward.
pub fn pane_entry(self: *const Self, forward: bool) ?*Window {
    return Tree.pane_at(self.tree, split_tree.pane_entry(self.pane_count(), forward)).active_tab();
}


/// The host window floats or is tiled with all its tabs: a move by the
/// pointer of the host window (its tag, the empty part of its tab bar, or
/// the pointer binding; HW21 of FEATURES.md), or the maximize of a tab of a
/// floating host window under a tiling layout (HW20, Window.toggle_maximize).
/// Each tab takes the state and keeps the host window; `toggle_floating` of
/// one tab would take it out (HW11). Refer to window.zig.
pub fn set_floating(self: *Self, floating: bool) void {
    log.debug("<{*}> floating: {} with {} tabs", .{ self, floating, self.tab_count() });
    const list = self.all_windows(ctx.gpa) catch |err| {
        log.err("<{*}> floating failed: {}", .{ self, err });
        return;
    };
    defer ctx.gpa.free(list);
    for (list) |window| window.toggle_floating_in_host(floating);
    ctx.manage_dirty(@src());
}


/// The maximized state (WS8) ends for all the tabs of the host window: a
/// drag of the host window out of the title area of the bar (HW21). A tab
/// that is not maximized stays as it is. Refer to window.zig.
pub fn unmaximize(self: *Self) void {
    const list = self.all_windows(ctx.gpa) catch |err| {
        log.err("<{*}> unmaximize failed: {}", .{ self, err });
        return;
    };
    defer ctx.gpa.free(list);
    for (list) |window| window.toggle_maximize(false);
}


/// All the tabs of this host window (one pane) go into the pane `pane` of
/// `target` at the gap `index`, in their order, as `add_to` puts one
/// window there: the active tab stays active and shows in the place of
/// `target`, and the tabs take its tags (a host window dropped on the tab
/// bar of another one, HW22). This host window goes. Nothing for a host
/// window with panes. Refer to tabs.Tabs.merge.
pub fn merge_into(self: *Self, target: *Self, pane: *Pane, index: usize) void {
    if (target == self or self.tree.* != .pane or self.tab_count() == 0) return;
    const source = self.tree.pane;
    const previous = target.active_window();
    const list = ctx.gpa.dupe(*Window, windows_of(source)) catch |err| {
        log.err("<{*}> merge into {*} failed: {}", .{ self, target, err });
        return;
    };
    defer ctx.gpa.free(list);
    pane.tabs.merge(ctx.gpa, list, source.tabs.active, index) catch |err| {
        log.err("<{*}> merge into {*} failed: {}", .{ self, target, err });
        return;
    };
    target.focused = pane;
    log.debug("<{*}> {} tabs merge into {*} at {}", .{ self, list.len, target, index });
    // The tabs go after the window of the target in the list of windows,
    // in their order, and take its place and its tags.
    var after: ?*Window = previous;
    for (list, 0..) |window, i| {
        window.host = target;
        log.debug("<{*}> {*} joins as tab {} of {}", .{ target, window, index + i, pane.tabs.len() });
        if (previous) |p| {
            window.tag = after.?.tag;
            target.take_place(window, p);
            window.link.remove();
            after.?.link.insert(&window.link);
            after = window;
        }
    }
    source.tabs.items.clearRetainingCapacity();
    self.destroy();
    ctx.manage_dirty(@src());
}


/// The windows `list` (the tabs of a moved window or of a moved host
/// window, the active one `active`) get a new pane on the side `direction`
/// of `pane`, `ratio` of its place (HW18): the pane keeps the rest. The new
/// pane is the focused one, and its active tab the window in the layout.
/// `direction` is not the center.
pub fn split_pane(self: *Self, pane: *Pane, direction: Direction, list: []const *Window, active: usize) void {
    std.debug.assert(direction != .center);
    const previous = self.active_window();
    const node = Tree.find_node(self.tree, pane.id) orelse return;
    for (list) |window| if (window.host) |old| if (old != self) {
        _ = old.remove(window);
    };
    const added = Tree.split(ctx.gpa, node, direction, split_tree.ratio, new_id(), new_id(), list, active) catch |err| {
        log.err("<{*}> split pane {} failed: {}", .{ self, pane.id, err });
        return;
    };
    self.focused = added;
    log.debug("<{*}> pane {} splits: pane {} at the {s} with {} tabs, {} panes", .{ self, pane.id, added.id, @tagName(direction), list.len, self.pane_count() });
    var after: ?*Window = previous;
    for (list) |window| {
        window.host = self;
        if (previous) |p| {
            window.tag = after.?.tag;
            self.take_place(window, p);
            window.link.remove();
            after.?.link.insert(&window.link);
            after = window;
        }
    }
    ctx.manage_dirty(@src());
}


/// The share of the first side of the split `split_id` is `value` (a drag
/// of its band, HW15).
pub fn set_ratio(self: *Self, split_id: u32, value: f64) void {
    const node = Tree.find_node(self.tree, split_id) orelse return;
    if (node.* != .split) return;
    if (node.split.ratio == value) return;
    node.split.ratio = value;
    ctx.manage_dirty(@src());
}


/// `window` takes the geometry of `from`: the place of the host window.
fn take_place(self: *Self, window: *Window, from: *Window) void {
    _ = self;
    if (window == from) return;
    window.unbound_move(from.x, from.y);
    window.unbound_resize(from.width, from.height);
    window.geometry_undefined = from.geometry_undefined;
}


/// The place of the host window: the geometry of its window in the
/// layout, in the exclusive area of the output; for a maximized one, the
/// usable area less the border. null: no window, or no output.
pub fn place(self: *const Self) ?Rect {
    const active = self.active_window() orelse return null;
    const output = active.output orelse return null;
    if (active.maximize) {
        const border = active.maximize_border();
        return .{ .x = border, .y = border, .w = output.exclusive_width() - 2 * border, .h = output.exclusive_height() - 2 * border };
    }
    return .{ .x = active.x, .y = active.y, .w = active.width, .h = active.height };
}


/// The panes divide the place of the host window (HW15): after the layout
/// of the output, in each manage sequence, the active tab of each pane
/// gets the place of its pane (`pane_rect`), and the hidden tabs follow in
/// `Window.manage`. A host window of one pane: the whole place.
pub fn layout_panes(self: *Self) void {
    self.slots.clearRetainingCapacity();
    self.bands.clearRetainingCapacity();
    const active = self.active_window() orelse return;
    const r = self.place() orelse return;
    if (self.tree.* == .pane) {
        active.pane_rect = null;
        active.pane_top = true;
        self.slots.append(ctx.gpa, .{ .pane = self.tree.pane, .rect = r }) catch {};
        return;
    }
    Tree.slots(self.tree, r, split_tree.split_width, &self.slots, &self.bands, ctx.gpa) catch |err| {
        log.err("<{*}> layout of the panes failed: {}", .{ self, err });
        return;
    };
    for (self.slots.items) |slot| {
        const window = slot.pane.active_tab() orelse continue;
        window.pane_rect = slot.rect;
        window.pane_top = split_tree.top_row(slot.rect, r);
        log.debug("<{*}> pane {} ({s}) at ({}, {}) {}x{}", .{ self, slot.pane.id, window.app_id orelse "", slot.rect.x, slot.rect.y, slot.rect.w, slot.rect.h });
    }
    for (self.bands.items) |band| {
        log.debug("<{*}> band of split {} ({s}) at ({}, {}) {}x{}", .{ self, band.split.id(), @tagName(band.layout), band.rect.x, band.rect.y, band.rect.w, band.rect.h });
    }
}


/// The slot of the pane of `window` of the last `layout_panes`. null: no
/// slot yet.
pub fn slot_of(self: *const Self, pane: *const Pane) ?Tree.Slot {
    for (self.slots.items) |slot| if (slot.pane == pane) return slot;
    return null;
}


/// True when `pane` is the first pane of the top row: the tag of the
/// sandbox goes in its row (HW16).
pub fn has_tag(self: *const Self, pane: *const Pane) bool {
    return Tree.first_pane(self.tree) == pane;
}


/// The hidden tabs keep the geometry of the active tab, so a tab shows at
/// its size at once. Call it in a manage sequence, after the layout.
pub fn sync_geometry(self: *Self) void {
    const active = self.active_window() orelse return;
    const list = self.all_windows(ctx.gpa) catch return;
    defer ctx.gpa.free(list);
    for (list) |window| self.take_place(window, active);
}


// The bands between the panes.

/// Draw the bands between the panes as decorations of `window`, the window
/// of the host window in the layout, whose client is at (`node_x`,
/// `node_y`) of the exclusive area. Call it in the render of that window.
/// A band of a horizontal split in the top row goes up through the title
/// bar above a floating host window (HW15).
pub fn render_bands(self: *Self, window: *Window, node_x: i32, node_y: i32) void {
    if (self.band_owner != window) self.remove_bands();
    self.band_owner = window;
    while (self.band_surfaces.items.len > self.bands.items.len) {
        var last = self.band_surfaces.pop().?;
        last.deinit();
    }
    while (self.band_surfaces.items.len < self.bands.items.len) {
        var band: Band = undefined;
        band.init(window) catch |err| {
            log.err("<{*}> init band failed: {}", .{ self, err });
            return;
        };
        self.band_surfaces.append(ctx.gpa, band) catch |err| {
            band.deinit();
            log.err("<{*}> init band failed: {}", .{ self, err });
            return;
        };
    }
    const r = self.place() orelse return;
    const above = window.title_above_host();
    const bevel = window.border_bevel();
    const scale = if (window.output) |o| o.bar.scale else 120;
    for (self.bands.items, self.band_surfaces.items) |band, *surface| {
        const at = split_tree.band_place(band.rect, band.layout, r.y, above, node_x, node_y);
        surface.render(at.x, at.y, at.w, at.h, band.layout, bevel, scale);
    }
}


pub fn remove_bands(self: *Self) void {
    for (self.band_surfaces.items) |*band| band.deinit();
    self.band_surfaces.clearRetainingCapacity();
    self.band_owner = null;
}


/// True when `surface` is a band of this host window.
pub fn owns_band(self: *const Self, surface: *const anyopaque) bool {
    for (self.band_surfaces.items) |*band| if (band.owns(surface)) return true;
    return false;
}


/// The band with the surface `surface`, for a drag of it. null: not a
/// band of this host window.
pub fn band_at(self: *const Self, surface: *const anyopaque) ?Tree.Band {
    for (self.band_surfaces.items, 0..) |*band, i| {
        if (band.owns(surface) and i < self.bands.items.len) return self.bands.items[i];
    }
    return null;
}


// The host window that a window joins or goes into.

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


/// True when the moved window `window` can go into this host window
/// (HW10): the same cgroup, visible, not its own host window.
fn takes(self: *Self, window: *Window) bool {
    if (self == window.host) return false;
    const key = window.host_key() orelse return false;
    const active = self.active_window() orelse return false;
    const output = active.output orelse return false;
    if (!active.is_visible_in(output)) return false;
    return tabs_zig.can_merge(self.key, key);
}


/// The host window with a tab bar under the pointer at (`x`, `y`) in the
/// coordinates of the compositor, for a drop of the window `window` (a tab
/// that the pointer took out, or a window that it moves; it floats while
/// it moves, and takes the floating state of the host window as a tab): a
/// host window of the same cgroup, tiled or floating, not the one of
/// `window`. The tab bar is the title bar of the active tab of a pane.
/// Returns the host window, the pane and the gap of the drop. null: no tab
/// bar there, or another cgroup.
pub fn drop_target(window: *Window, x: i32, y: i32) ?struct { host: *Self, pane: *Pane, index: usize } {
    for (ctx.hosts.items) |host| {
        if (!host.takes(window)) continue;
        for (host.slots.items) |slot| {
            const active = slot.pane.active_tab() orelse continue;
            const index = active.tab_drop_index(x, y) orelse continue;
            return .{ .host = host, .pane = slot.pane, .index = index };
        }
    }
    return null;
}


/// The target of a drop of the moved window `window` on the client of a
/// pane (HW18): the pane under the pointer at (`x`, `y`) in the
/// coordinates of the compositor, of a host window that takes the window,
/// and the side of the pane nearest to the pointer (the center: the tabs
/// of the pane). `from_pane` is the pane that the window left by the drag
/// (0: none): a drop at its center gives the window a host window of its
/// own, so it is no target. `rect` is the client of the pane in the
/// coordinates of the compositor, and `part` the part of it that the
/// window gets, for the overlay. null: no pane there.
pub fn pane_drop_target(window: *Window, x: i32, y: i32, from_pane: u32) ?PaneDrop {
    for (ctx.hosts.items) |host| {
        if (!host.takes(window)) continue;
        const active = host.active_window() orelse continue;
        const output = active.output orelse continue;
        for (host.slots.items) |slot| {
            // The client of the pane: its place without the row of tabs
            // inside it (a maximized host window has its place in the
            // slot, not in the geometry of its window).
            const shown = slot.pane.active_tab() orelse continue;
            const inset = shown.row_inset();
            const rect: Rect = .{ .x = output.exclusive_x() + slot.rect.x, .y = output.exclusive_y() + slot.rect.y + inset, .w = slot.rect.w, .h = @max(1, slot.rect.h - inset) };
            if (x < rect.x or x >= rect.x + rect.w or y < rect.y or y >= rect.y + rect.h) continue;
            const direction = split_tree.drop_direction(x - rect.x, y - rect.y, rect.w, rect.h, split_tree.zone);
            if (direction == .center and slot.pane.id == from_pane) return null;
            const part = split_tree.drop_part(direction, rect.w, rect.h, split_tree.ratio);
            return .{
                .host = host,
                .pane = slot.pane,
                .direction = direction,
                .part = .{ .x = rect.x + part.x, .y = rect.y + part.y, .w = part.w, .h = part.h },
            };
        }
    }
    return null;
}

pub const PaneDrop = struct {
    host: *Self,
    pane: *Pane,
    direction: Direction,
    part: Rect,
};
