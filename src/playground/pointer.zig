//! The pointer of the playground: a click presses a button, selects a tab
//! and focuses a window; a drag moves a tab (along its row, into a row of a
//! host window of its cgroup, onto a pane to split it, or out to a new host
//! window: HW9, HW10, HW18), a window (by its caption or its tag, with all
//! its tabs: HW21; dropped on the row of a host window of its cgroup, its
//! tabs go there: HW10, HW22) or the band between two panes (HW15); a
//! double click on a tab gives it a host window of its own. The hits come from the regions of the last frame
//! (canvas.zig); the changes go to the scene (scene.zig, split_tree.zig),
//! as tabs.zig and host.zig change the host windows of kwm.
//!
//! The functions take the `Ctx` of the last frame (draw.zig), and return
//! what the page must do: draw again, and show the scene again when it
//! changed.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

const tab_bar = @import("lib").tabs.tab_bar;
const tabs_zig = @import("lib").tabs;
const border_resize = @import("lib").window.border_resize;

const scene_zig = @import("scene.zig");
const split_tree = @import("lib").tabs.split_tree;
const canvas_zig = @import("canvas.zig");
const draw = @import("draw.zig");

const Scene = scene_zig.Scene;
const Tree = scene_zig.Tree;
const Window = scene_zig.Window;
const Pane = scene_zig.Pane;
const Hit = canvas_zig.Hit;
const Rect = canvas_zig.Rect;
const Ctx = draw.Ctx;


pub const Point = struct { x: i32, y: i32 };

/// The tag, the tab or the close button of a tab below the pointer.
pub const Hover = struct {
    kind: enum { tag, tab, close },
    win: u32,
    pane: u32,
    tab: ?usize = null,
    truncated: bool = false,

    fn same(a: Hover, b: Hover) bool {
        return a.kind == b.kind and a.win == b.win and a.pane == b.pane and std.meta.eql(a.tab, b.tab);
    }
};

/// The close button of a tab while the button is down.
pub const Held = struct {
    win: u32,
    pane: u32,
    tab: usize,
    /// The pointer is still on it.
    over: bool,
};

pub const Source = struct { win: u32, pane: u32, tab: usize };

/// Where a drop puts the dragged tab.
pub const Target = union(enum) {
    /// A new host window.
    detach,
    /// The tab stays: it is alone in its pane.
    stay,
    /// The gap `index` of the tabs of a pane.
    insert: struct { win: u32, pane: u32, index: usize },
    /// A split of a pane at an edge (`rect`: the client of the pane on
    /// the screen).
    split: struct { win: u32, pane: u32, direction: split_tree.Direction, rect: Rect },
    /// Another cgroup: refused.
    refused: struct { win: u32, rect: Rect },
};

pub const Drag = struct {
    kind: enum { tab, move, ratio, resize },
    started: bool = false,
    /// The press, on the screen.
    start: Point,
    hit: ?Hit,
    hit_rect: Rect,
    /// The tab (kind tab).
    src: Source = .{ .win = 0, .pane = 0, .tab = 0 },
    /// The offset of the pointer in the tab (physical pixels), or in the
    /// window (logical pixels).
    grab: Point = .{ .x = 0, .y = 0 },
    target: ?Target = null,
    /// The window of a move, of a resize, or of the band of a ratio.
    win: u32 = 0,
    band: ?Hit.Band = null,
    /// The edges that a resize moves (DR5), and the place of the window at
    /// the press, logical pixels.
    edges: ?border_resize.Edges = null,
    start_rect: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
};

/// The pointer of the page: the sizing pointers over a split bar and over
/// the border of a window. The order is the one of the names in
/// playground.js.
pub const Cursor = enum { default, col_resize, row_resize, ew_resize, ns_resize, nwse_resize, nesw_resize };

/// The least size of a window after a resize by the user (WS12:
/// resize.min_width and resize.min_height of config.def.zon). A window that
/// is smaller at the start keeps its size.
const min_width = 200;
const min_height = 100;

/// The edges of the border of `win` under the pointer `p`, for a resize
/// (DR5): `rect` is the frame of the window on the screen (the region of
/// kind window: the border around the title bar and the client). null: not
/// on the border, or a window without a border (maximized, or client side
/// decorations with the raised style). The playground has no layout: every
/// window with a border resizes as a floating one.
fn edges_at(ctx: *const Ctx, win: *const Window, rect: Rect, p: Point) ?border_resize.Edges {
    if (win.maximized) return null;
    if (win.decorations != .ssd and ctx.cfg.border_style != .flat) return null;
    return border_resize.edges(ctx.p2l(p.x - rect.x), ctx.p2l(p.y - rect.y), ctx.p2l(rect.w), ctx.p2l(rect.h), ctx.cfg.border_width);
}

/// The sizing pointer of the edges: a corner moves two edges.
fn resize_cursor(e: border_resize.Edges) Cursor {
    if (e.horizontal != null and e.vertical != null) {
        return if (e.horizontal.? == e.vertical.?) .nwse_resize else .nesw_resize;
    }
    return if (e.horizontal != null) .ew_resize else .ns_resize;
}

/// What the page does after an event.
pub const Result = struct {
    repaint: bool = false,
    scene_changed: bool = false,

    pub fn flags(self: Result) u32 {
        return (if (self.repaint) @as(u32, 1) else 0) | (if (self.scene_changed) @as(u32, 2) else 0);
    }
};

/// The state of the pointer.
pub const State = struct {
    gpa: Allocator,
    pointer: ?Point = null,
    hover: ?Hover = null,
    drag: ?Drag = null,
    held: ?Held = null,
    /// The pressed buttons, by id (refer to canvas.Hit.press).
    pressed: std.StringHashMapUnmanaged(void) = .empty,

    pub fn init(gpa: Allocator) State {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *State) void {
        var it = self.pressed.keyIterator();
        while (it.next()) |k| self.gpa.free(k.*);
        self.pressed.deinit(self.gpa);
    }

    pub fn is_pressed(self: *const State, id: []const u8) bool {
        return self.pressed.contains(id);
    }

    /// A click on a button: pressed, or up again.
    pub fn toggle_pressed(self: *State, id: []const u8) !void {
        if (self.pressed.fetchRemove(id)) |kv| {
            self.gpa.free(kv.key);
            return;
        }
        const owned = try self.gpa.dupe(u8, id);
        errdefer self.gpa.free(owned);
        try self.pressed.put(self.gpa, owned, {});
    }
};


/// The distance of a drag before it starts, in physical pixels.
const drag_distance = 5;


fn hit_at(ctx: *const Ctx, p: Point) ?*const canvas_zig.Region {
    return ctx.c.hit_at(p.x, p.y);
}

/// The close button of a tab below the pointer.
fn tab_close_at(ctx: *const Ctx, p: Point) ?Hit {
    const r = hit_at(ctx, p) orelse return null;
    const h = r.hit.?;
    return if (h.kind == .close and h.tab != null) h else null;
}

fn pane_of(ctx: *const Ctx, h: Hit) ?struct { win: *Window, pane: *Pane } {
    const win = ctx.sc.window_by_id(h.win) orelse return null;
    const pane = Scene.find_pane(win.tree, h.pane) orelse return null;
    return .{ .win = win, .pane = pane };
}


/// The pointer button `button` (0: left) went down at (`x`, `y`) of the
/// screen.
pub fn down(ctx: *Ctx, ps: *State, x: i32, y: i32, button: u32) Result {
    if (button != 0) return .{};
    const p: Point = .{ .x = x, .y = y };
    ps.pointer = p;
    if (tab_close_at(ctx, p)) |close| {
        // The button is down: pressed while the pointer stays on it.
        ps.held = .{ .win = close.win, .pane = close.pane, .tab = close.tab.?, .over = true };
        return .{ .repaint = true };
    }
    const r = hit_at(ctx, p);
    ps.drag = .{
        .kind = .move,
        .start = p,
        .hit = if (r) |region| region.hit else null,
        .hit_rect = if (r) |region| region.rect else .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    };
    return .{};
}

/// The pointer moved to (`x`, `y`).
pub fn move(ctx: *Ctx, ps: *State, x: i32, y: i32) Result {
    const p: Point = .{ .x = x, .y = y };
    ps.pointer = p;
    if (ps.held) |*held| {
        const close = tab_close_at(ctx, p);
        const over = if (close) |cl| cl.win == held.win and cl.pane == held.pane and cl.tab.? == held.tab else false;
        if (over != held.over) {
            held.over = over;
            return .{ .repaint = true };
        }
        return .{};
    }
    var result: Result = .{};
    if (ps.drag) |*d| {
        if (!d.started) {
            const dx = p.x - d.start.x;
            const dy = p.y - d.start.y;
            if (dx * dx + dy * dy >= drag_distance * drag_distance) begin_drag(ctx, ps);
        }
    }
    if (ps.drag) |*d| if (d.started) {
        update_drag_target(ctx, ps);
        result.repaint = true;
        if (d.kind != .tab) result.scene_changed = true;
        return result;
    };
    return update_hover(ctx, ps);
}

/// The pointer button went up.
pub fn up(ctx: *Ctx, ps: *State) Result {
    if (ps.held) |held| {
        var result: Result = .{ .repaint = true };
        if (held.over) if (pane_of(ctx, .{ .kind = .close, .win = held.win, .pane = held.pane })) |found| {
            if (held.tab < found.pane.tabs.len()) {
                _ = take_tab(ctx.sc, found.win, found.pane, held.tab);
                result.scene_changed = true;
            }
        };
        ps.held = null;
        ps.hover = null;
        _ = update_hover(ctx, ps);
        return result;
    }
    const d = ps.drag orelse return .{};
    var result: Result = .{ .repaint = true };
    if (d.started) {
        if (drop(ctx, ps)) result.scene_changed = true;
    } else if (click(ctx, ps, d.hit)) {
        result.scene_changed = true;
    }
    ps.drag = null;
    _ = update_hover(ctx, ps);
    return result;
}

/// The pointer left the screen.
pub fn leave(ps: *State) Result {
    if (ps.drag) |d| if (d.started) return .{};
    ps.pointer = null;
    if (ps.hover != null) {
        ps.hover = null;
        return .{ .repaint = true };
    }
    return .{};
}

/// A double click at (`x`, `y`): a tab gets a host window of its own.
pub fn dblclick(ctx: *Ctx, ps: *State, x: i32, y: i32) Result {
    _ = ps;
    const r = hit_at(ctx, .{ .x = x, .y = y }) orelse return .{};
    const h = r.hit.?;
    if (h.kind != .tab) return .{};
    const found = pane_of(ctx, h) orelse return .{};
    if (Scene.tab_count(found.win.tree) < 2) return .{};
    detach_tab(ctx.sc, found.win, found.pane, h.tab.?, .{ .x = found.win.x + 32, .y = found.win.y + 32 }) catch return .{};
    return .{ .repaint = true, .scene_changed = true };
}

/// The drag starts: of a tab, of the band between two panes, or of a window
/// by its tag or its caption (a maximized window does not move).
fn begin_drag(ctx: *Ctx, ps: *State) void {
    const d = &ps.drag.?;
    const h = d.hit orelse {
        ps.drag = null;
        return;
    };
    const win = ctx.sc.window_by_id(h.win) orelse {
        ps.drag = null;
        return;
    };
    switch (h.kind) {
        .tab => {
            if (!draw.hosted(ctx.cfg, win)) {
                ps.drag = null;
                return;
            }
            d.kind = .tab;
            d.src = .{ .win = win.id, .pane = h.pane, .tab = h.tab orelse 0 };
            d.grab = .{ .x = d.start.x - d.hit_rect.x, .y = d.start.y - d.hit_rect.y };
            d.target = null;
        },
        .band => {
            d.kind = .ratio;
            d.win = win.id;
            d.band = h.band;
        },
        .tag, .titlebar => {
            if (win.maximized) {
                ps.drag = null;
                return;
            }
            d.kind = .move;
            d.win = win.id;
            d.grab = .{ .x = ctx.p2l(d.start.x) - win.x, .y = ctx.p2l(d.start.y) - win.y };
        },
        .window => {
            // The border: a resize of the edges under the press (DR5).
            const e = edges_at(ctx, win, d.hit_rect, d.start) orelse {
                ps.drag = null;
                return;
            };
            d.kind = .resize;
            d.win = win.id;
            d.edges = e;
            d.start_rect = .{ .x = win.x, .y = win.y, .w = win.w, .h = win.h };
        },
        else => {
            ps.drag = null;
            return;
        },
    }
    d.started = true;
    ps.hover = null;
    ctx.sc.focus_window(win);
}

/// The target of the drag at the pointer. A move: the window follows; over
/// the row of a host window of its cgroup, a window of one pane can merge
/// into it: its tabs go there (HW10, HW22). A ratio: the band follows. A tab: a place between the
/// tabs of a row of its cgroup, a split at the nearest edge of a pane of its
/// cgroup or the end of its tabs near its center (HW18), else a new host
/// window.
fn update_drag_target(ctx: *Ctx, ps: *State) void {
    const d = &ps.drag.?;
    const p = ps.pointer.?;
    switch (d.kind) {
        .move => {
            const win = ctx.sc.window_by_id(d.win) orelse return;
            win.x = ctx.p2l(p.x) - d.grab.x;
            win.y = ctx.p2l(p.y) - d.grab.y;
            d.target = null;
            // A window of one pane over the row of a host window of its
            // cgroup: its tabs go there, in their order (HW22). A window
            // with panes has no place in a row.
            if (win.tree.* != .pane or !draw.hosted(ctx.cfg, win)) return;
            const r = hit_at(ctx, p) orelse return;
            const h = r.hit.?;
            if (h.win == win.id or h.kind != .titlebar and h.kind != .tag and h.kind != .tab and h.kind != .close) return;
            const other = ctx.sc.window_by_id(h.win) orelse return;
            if (!draw.hosted(ctx.cfg, other) or !tabs_zig.can_merge(draw.cgroup_of(ctx.cfg, win), draw.cgroup_of(ctx.cfg, other))) return;
            const tb = ctx.c.tabbar_of(other.id, h.pane) orelse ctx.c.tabbar_of(other.id, null);
            const pane = if (Scene.find_pane(other.tree, h.pane)) |pn| pn else Scene.focused_pane(other);
            d.target = .{ .insert = .{ .win = other.id, .pane = pane.id, .index = if (tb) |t| drop_index(t, p.x) else pane.tabs.len() } };
            return;
        },
        .resize => {
            // The edges follow the pointer; the other edges stay (DR5), and
            // the size does not go below the minimum (WS12).
            const win = ctx.sc.window_by_id(d.win) orelse return;
            const e = d.edges orelse return;
            const dx = ctx.p2l(p.x) - ctx.p2l(d.start.x);
            const dy = ctx.p2l(p.y) - ctx.p2l(d.start.y);
            const s = d.start_rect;
            if (e.horizontal) |dir| {
                const w = border_resize.size(s.w, if (dir == .forward) dx else -dx, min_width, 0, 0);
                win.w = w;
                if (dir == .reverse) win.x = s.x + s.w - w;
            }
            if (e.vertical) |dir| {
                const h = border_resize.size(s.h, if (dir == .forward) dy else -dy, min_height, 0, 0);
                win.h = h;
                if (dir == .reverse) win.y = s.y + s.h - h;
            }
        },
        .ratio => {
            const band = d.band orelse return;
            const win = ctx.sc.window_by_id(d.win) orelse return;
            const node = Scene.find_node(win.tree, band.split) orelse return;
            if (node.* != .split) return;
            const along = band.layout == .horizontal;
            const pos = ctx.p2l(if (along) p.x else p.y) - (if (along) band.box.x else band.box.y);
            node.split.ratio = split_tree.ratio_at(pos, if (along) band.box.w else band.box.h, split_tree.split_width, split_tree.min_size);
            return;
        },
        .tab => {},
    }
    d.target = .detach;
    const src_win = ctx.sc.window_by_id(d.src.win) orelse return;
    const r = hit_at(ctx, p) orelse return;
    const h = r.hit.?;
    const win = ctx.sc.window_by_id(h.win) orelse return;
    if (!draw.hosted(ctx.cfg, win)) return;
    const other = !tabs_zig.can_merge(draw.cgroup_of(ctx.cfg, src_win), draw.cgroup_of(ctx.cfg, win));
    switch (h.kind) {
        .titlebar, .tag, .tab, .close => {
            const tb = ctx.c.tabbar_of(win.id, h.pane) orelse ctx.c.tabbar_of(win.id, null);
            if (other) {
                d.target = .{ .refused = .{ .win = win.id, .rect = if (tb) |t| t.rect else r.rect } };
                return;
            }
            const pane = if (Scene.find_pane(win.tree, h.pane)) |pn| pn else Scene.focused_pane(win);
            d.target = .{ .insert = .{ .win = win.id, .pane = pane.id, .index = if (tb) |t| drop_index(t, p.x) else pane.tabs.len() } };
        },
        .client => {
            const pane = Scene.find_pane(win.tree, h.pane) orelse return;
            if (other) {
                d.target = .{ .refused = .{ .win = win.id, .rect = r.rect } };
                return;
            }
            const direction = split_tree.drop_direction(p.x - r.rect.x, p.y - r.rect.y, r.rect.w, r.rect.h, split_tree.zone);
            // The center of the pane of the tab itself: a new host window (a
            // maximized window leaves no other place for that).
            if (direction == .center and pane.id == d.src.pane) return;
            if (direction == .center) {
                d.target = .{ .insert = .{ .win = win.id, .pane = pane.id, .index = pane.tabs.len() } };
            } else if (pane.id == d.src.pane and pane.tabs.len() == 1) {
                d.target = .stay;
            } else {
                d.target = .{ .split = .{ .win = win.id, .pane = pane.id, .direction = direction, .rect = r.rect } };
            }
        },
        else => {},
    }
}

/// The index of a drop at `x` in the row `tb`: the count of tabs with the
/// center before `x` (tab_bar.drop_index).
fn drop_index(tb: *const canvas_zig.TabBar, x: i32) usize {
    var places: [64]tab_bar.Place = undefined;
    const n = @min(tb.lefts.len, places.len);
    for (0..n) |i| places[i] = .{ .x = tb.lefts[i], .width = tb.rights[i] - tb.lefts[i] };
    return tab_bar.drop_index(places[0..n], x);
}

/// The drop. Returns true when the scene changed (also after a refused drop
/// or a move: the focus changed at the start of the drag).
fn drop(ctx: *Ctx, ps: *State) bool {
    const d = ps.drag.?;
    const sc = ctx.sc;
    if (d.kind == .move) {
        if (d.target) |t| if (t == .insert) {
            const win = sc.window_by_id(d.win) orelse return true;
            const dest = pane_of(ctx, .{ .kind = .tab, .win = t.insert.win, .pane = t.insert.pane }) orelse return true;
            merge_window(sc, win, dest.win, dest.pane, t.insert.index) catch {};
        };
        return true;
    }
    if (d.kind != .tab) return true;
    const t = d.target orelse return true;
    const src = pane_of(ctx, .{ .kind = .tab, .win = d.src.win, .pane = d.src.pane }) orelse return true;
    if (d.src.tab >= src.pane.tabs.len()) return true;
    switch (t) {
        .insert => |ins| {
            const dest = pane_of(ctx, .{ .kind = .tab, .win = ins.win, .pane = ins.pane }) orelse return true;
            move_tab(sc, src.win, src.pane, d.src.tab, dest.win, dest.pane, ins.index) catch {};
        },
        .split => |sp| {
            const dest = pane_of(ctx, .{ .kind = .tab, .win = sp.win, .pane = sp.pane }) orelse return true;
            split_tab(sc, src.win, src.pane, d.src.tab, dest.win, dest.pane, sp.direction) catch {};
        },
        .detach => detach_tab(sc, src.win, src.pane, d.src.tab, draw.detach_origin(ctx, src.win)) catch {},
        .stay, .refused => {},
    }
    return true;
}

/// A click: a button toggles its pressed look; a tab becomes active; the
/// window gets the focus. Returns true when the scene changed.
fn click(ctx: *Ctx, ps: *State, hit: ?Hit) bool {
    const h = hit orelse return false;
    if (h.press) |id| ps.toggle_pressed(id) catch {};
    const win = ctx.sc.window_by_id(h.win) orelse return false;
    if (Scene.find_pane(win.tree, h.pane)) |pane| {
        if (h.kind == .tab) if (h.tab) |i| if (i < pane.tabs.len()) {
            pane.tabs.active = i;
        };
        Scene.set_focused_pane(win, pane);
    }
    ctx.sc.focus_window(win);
    return true;
}

/// The tag, the tab or the close button of a tab below the pointer.
fn update_hover(ctx: *Ctx, ps: *State) Result {
    const next: ?Hover = blk: {
        const p = ps.pointer orelse break :blk null;
        const r = hit_at(ctx, p) orelse break :blk null;
        const h = r.hit.?;
        break :blk switch (h.kind) {
            .tag => .{ .kind = .tag, .win = h.win, .pane = h.pane },
            .tab => .{ .kind = .tab, .win = h.win, .pane = h.pane, .tab = h.tab, .truncated = h.truncated },
            .close => if (h.tab != null) .{ .kind = .close, .win = h.win, .pane = h.pane, .tab = h.tab } else null,
            else => null,
        };
    };
    const same = if (ps.hover) |a| (if (next) |b| a.same(b) else false) else next == null;
    if (!same) {
        ps.hover = next;
        return .{ .repaint = true };
    }
    // The tooltip follows the pointer.
    if (next) |hv| if ((draw.tooltip_lines(ctx, hv) catch null) != null) return .{ .repaint = true };
    return .{};
}

/// The pointer: the sizing pointer on a split bar, and on the border of a
/// window (DR5: the edge, or the two edges of a corner).
pub fn cursor(ctx: *const Ctx, ps: *const State) Cursor {
    const p = ps.pointer orelse return .default;
    if (ps.drag) |d| if (d.started) {
        if (d.kind == .ratio) return if (d.band.?.layout == .horizontal) .col_resize else .row_resize;
        if (d.kind == .resize) return resize_cursor(d.edges.?);
    };
    const r = hit_at(ctx, p) orelse return .default;
    const h = r.hit.?;
    if (h.kind == .band) return if (h.band.?.layout == .horizontal) .col_resize else .row_resize;
    if (h.kind == .window) {
        const win = ctx.sc.window_by_id(h.win) orelse return .default;
        if (edges_at(ctx, win, r.rect, p)) |e| return resize_cursor(e);
    }
    return .default;
}


// The changes of the scene.

/// The tab `i` of the pane `pane` of `win` leaves. The next tab of the pane
/// shows (tabs.active_after_removal); an empty pane leaves the tree of the
/// window (its sibling takes its place, HW19); the window without panes
/// goes. Returns the tab.
pub fn take_tab(sc: *Scene, win: *Window, pane: *Pane, i: usize) scene_zig.Tab {
    const len = pane.tabs.len();
    const next = tabs_zig.active_after_removal(@min(pane.tabs.active, len - 1), i, len);
    const tab = pane.tabs.items.orderedRemove(i);
    if (next) |n| {
        pane.tabs.active = n;
        return tab;
    }
    const fp = Scene.focused_pane(win);
    const fp_id = fp.id;
    if (!Tree.remove(sc.allocator(), win.tree, pane.id)) {
        sc.remove_window(win);
        return tab;
    }
    Scene.set_focused_pane(win, Scene.find_pane(win.tree, fp_id));
    return tab;
}

/// The tab `i` of the pane `sp` of `sw` goes to the pane `dp` of `dw`, at
/// the gap `index` (tabs.moved_index in the same pane).
pub fn move_tab(sc: *Scene, sw: *Window, sp: *Pane, i: usize, dw: *Window, dp: *Pane, index: usize) !void {
    if (sp == dp) {
        const len = sp.tabs.len();
        if (tabs_zig.moved_index(i, @min(index, len), len)) |to| {
            const tab = sp.tabs.items.orderedRemove(i);
            try sp.tabs.items.insert(sc.allocator(), to, tab);
            sp.tabs.active = to;
        } else {
            sp.tabs.active = i;
        }
        Scene.set_focused_pane(dw, dp);
        sc.focus_window(dw);
        return;
    }
    const tab = take_tab(sc, sw, sp, i);
    const dest = dp;
    const at = @min(index, dest.tabs.len());
    try dest.tabs.items.insert(sc.allocator(), at, tab);
    dest.tabs.active = at;
    Scene.set_focused_pane(dw, dest);
    sc.focus_window(dw);
}

/// The tab `i` of the pane `sp` of `sw` gets a pane of its own on the side
/// `direction` of the pane `dp` of `dw` (HW18). A tab alone in `dp` stays.
pub fn split_tab(sc: *Scene, sw: *Window, sp: *Pane, i: usize, dw: *Window, dp: *Pane, direction: split_tree.Direction) !void {
    if (sp == dp and sp.tabs.len() == 1) return;
    const dp_id = dp.id;
    const tab = take_tab(sc, sw, sp, i);
    // The pane can have moved in the tree: find it again.
    const node = Scene.find_node(dw.tree, dp_id) orelse return;
    const added = try Tree.split(sc.allocator(), node, direction, split_tree.ratio, sc.new_id(), sc.new_id(), &.{tab}, 0);
    Scene.set_focused_pane(dw, added);
    sc.focus_window(dw);
}

/// All the tabs of the window `win` (one pane) go to the pane `dp` of `dw`
/// at the gap `index`, in their order; the active tab of `win` stays active,
/// `dp` is the focused pane and `dw` gets the focus (HW22, as host.merge_into
/// and tabs.Tabs.merge in kwm). `win` goes. A window with panes stays.
pub fn merge_window(sc: *Scene, win: *Window, dw: *Window, dp: *Pane, index: usize) !void {
    if (win == dw or win.tree.* != .pane) return;
    const src = win.tree.pane;
    const len = src.tabs.len();
    if (len == 0) return;
    const at = @min(index, dp.tabs.len());
    try dp.tabs.items.insertSlice(sc.allocator(), at, src.tabs.items.items);
    dp.tabs.active = tabs_zig.merged_active(at, @min(src.tabs.active, len - 1), len);
    src.tabs.items.clearRetainingCapacity();
    sc.remove_window(win);
    Scene.set_focused_pane(dw, dp);
    sc.focus_window(dw);
}

/// The tab `i` of the pane `pane` of `win` gets a host window of its own at
/// `where` (logical pixels). The only tab of the window: the window moves
/// there. Never a second maximized window: the new host window has the
/// size of before of its window.
pub fn detach_tab(sc: *Scene, win: *Window, pane: *Pane, i: usize, where: Point) !void {
    if (Scene.tab_count(win.tree) == 1) {
        win.x = where.x;
        win.y = where.y;
        sc.focus_window(win);
        return;
    }
    const tab = take_tab(sc, win, pane, i);
    const nw = try sc.add_window(.{
        .id = sc.new_id(),
        .x = where.x,
        .y = where.y,
        .w = win.w,
        .h = win.h,
        .floating = win.floating,
        .decorations = win.decorations,
        .sandbox = win.sandbox,
        .tree = try sc.new_pane(&.{tab}, 0),
    });
    sc.focus_window(nw);
}


// The demo states of the URL.

/// `#hover=tag:0`, `#hover=tab:0:1` (the window 0, its tab 1) or
/// `#hover=tab:0.2:1` (its pane 2): the pointer on that part. Returns true
/// when the part exists.
pub fn demo_hover(ctx: *Ctx, ps: *State, spec: []const u8) bool {
    var parts = mem.splitScalar(u8, spec, ':');
    const kind_s = parts.next() orelse return false;
    const w = parts.next() orelse return false;
    const t = parts.next();
    const kind: Hit.Kind = if (mem.eql(u8, kind_s, "tag")) .tag else if (mem.eql(u8, kind_s, "tab")) .tab else if (mem.eql(u8, kind_s, "close")) .close else return false;
    const r = demo_find(ctx, kind, w, t) orelse return false;
    ps.pointer = .{ .x = r.rect.x + @divFloor(r.rect.w, 2), .y = r.rect.y + @divFloor(r.rect.h, 2) };
    const h = r.hit.?;
    ps.hover = .{ .kind = switch (kind) {
        .tag => .tag,
        .tab => .tab,
        else => .close,
    }, .win = h.win, .pane = h.pane, .tab = h.tab, .truncated = h.truncated };
    return true;
}

/// `#drag=0:1@640,300` (the tab 1 of the window 0 dragged to the logical
/// place 640, 300; a pane: `0.2:1`). Returns true when the tab exists.
pub fn demo_drag(ctx: *Ctx, ps: *State, spec: []const u8) bool {
    const at = mem.indexOfScalar(u8, spec, '@') orelse return false;
    var parts = mem.splitScalar(u8, spec[0..at], ':');
    const w = parts.next() orelse return false;
    const t = parts.next() orelse return false;
    var xy = mem.splitScalar(u8, spec[at + 1 ..], ',');
    const lx = std.fmt.parseInt(i32, xy.next() orelse return false, 10) catch return false;
    const ly = std.fmt.parseInt(i32, xy.next() orelse return false, 10) catch return false;
    const r = demo_find(ctx, .tab, w, t) orelse return false;
    const p: Point = .{ .x = r.rect.x + 8, .y = r.rect.y + 8 };
    ps.pointer = p;
    ps.drag = .{ .kind = .move, .start = p, .hit = r.hit, .hit_rect = r.rect };
    begin_drag(ctx, ps);
    if (ps.drag == null) return false;
    ps.pointer = .{ .x = ctx.l2p(lx), .y = ctx.l2p(ly) };
    update_drag_target(ctx, ps);
    return true;
}

/// `#move=0@640,300` (the window 0 moved by its tag to the logical place
/// 640, 300: the pointer holds the tag there, and the row of a host window
/// of its cgroup under the pointer shows the gap of the drop, HW21, HW22).
/// Returns true when the window has a tag.
pub fn demo_move(ctx: *Ctx, ps: *State, spec: []const u8) bool {
    const at = mem.indexOfScalar(u8, spec, '@') orelse return false;
    var xy = mem.splitScalar(u8, spec[at + 1 ..], ',');
    const lx = std.fmt.parseInt(i32, xy.next() orelse return false, 10) catch return false;
    const ly = std.fmt.parseInt(i32, xy.next() orelse return false, 10) catch return false;
    const r = demo_find(ctx, .tag, spec[0..at], null) orelse return false;
    const p: Point = .{ .x = r.rect.x + 8, .y = r.rect.y + 8 };
    ps.pointer = p;
    ps.drag = .{ .kind = .move, .start = p, .hit = r.hit, .hit_rect = r.rect };
    begin_drag(ctx, ps);
    if (ps.drag == null) return false;
    ps.pointer = .{ .x = ctx.l2p(lx), .y = ctx.l2p(ly) };
    update_drag_target(ctx, ps);
    return true;
}

/// The region of the kind `kind` of the window `w` ("0", or "0.2" for its
/// pane 2) and the tab `t`.
fn demo_find(ctx: *Ctx, kind: Hit.Kind, w: []const u8, t: ?[]const u8) ?*const canvas_zig.Region {
    var wp = mem.splitScalar(u8, w, '.');
    const wi = std.fmt.parseInt(usize, wp.next() orelse return null, 10) catch return null;
    if (wi >= ctx.sc.windows.items.len) return null;
    const win = ctx.sc.windows.items[wi];
    const pane: ?*Pane = if (wp.next()) |pi| Scene.pane_at(win.tree, std.fmt.parseInt(usize, pi, 10) catch return null) else null;
    const tab: ?usize = if (t) |s| (std.fmt.parseInt(usize, s, 10) catch return null) else null;
    for (ctx.c.regions.items) |*r| {
        const h = r.hit orelse continue;
        if (h.kind != kind or h.win != win.id) continue;
        if (pane) |pn| if (h.pane != pn.id) continue;
        if (tab) |ti| if (h.tab != ti) continue;
        return r;
    }
    return null;
}


// The tests: the changes of the scene.

test "take_tab: the next tab shows; the last tab of a pane removes the pane; of a window, the window" {
    var sc: Scene = .init(testing.allocator);
    defer sc.deinit();
    const win = try sc.add_window(.{ .id = sc.new_id(), .focused = true, .tree = try sc.new_pane(&.{ .{ .title = "a" }, .{ .title = "b" }, .{ .title = "c" } }, 2) });
    const other = try sc.add_window(.{ .id = sc.new_id(), .tree = try sc.new_pane(&.{.{ .title = "o" }}, 0) });
    const pane = win.tree.pane;
    try testing.expectEqualStrings("c", take_tab(&sc, win, pane, 2).title);
    try testing.expectEqual(@as(usize, 1), pane.tabs.active);
    try testing.expectEqualStrings("a", take_tab(&sc, win, pane, 0).title);
    try testing.expectEqual(@as(usize, 0), pane.tabs.active);
    try testing.expectEqualStrings("b", take_tab(&sc, win, pane, 0).title);
    try testing.expectEqual(@as(usize, 1), sc.windows.items.len);
    try testing.expect(other.focused);
}

test "split_tab and take_tab with panes: the sibling takes the place" {
    var sc: Scene = .init(testing.allocator);
    defer sc.deinit();
    const win = try sc.add_window(.{ .id = sc.new_id(), .focused = true, .tree = try sc.new_pane(&.{ .{ .title = "a" }, .{ .title = "b" } }, 0) });
    const pane = win.tree.pane;
    try split_tab(&sc, win, pane, 1, win, pane, .right);
    try testing.expect(win.tree.* == .split);
    try testing.expectEqual(@as(usize, 2), Scene.pane_count(win.tree));
    try testing.expectEqualStrings("a", win.tree.split.left.pane.tabs.items.items[0].title);
    try testing.expectEqualStrings("b", win.tree.split.right.pane.tabs.items.items[0].title);
    // The new pane has the focus.
    try testing.expectEqual(@as(usize, 1), win.pane);
    try testing.expectEqualStrings("b", Scene.active_tab(win).title);
    // The last tab of the right pane goes: the left pane is the tree.
    _ = take_tab(&sc, win, win.tree.split.right.pane, 0);
    try testing.expect(win.tree.* == .pane);
    try testing.expectEqualStrings("a", Scene.active_tab(win).title);
    try testing.expectEqual(@as(usize, 0), win.pane);
}

test "merge_window: all the tabs go to the gap, in their order, the active one active; a window with panes stays" {
    var sc: Scene = .init(testing.allocator);
    defer sc.deinit();
    const a = try sc.add_window(.{ .id = sc.new_id(), .focused = true, .sandbox = .controls, .tree = try sc.new_pane(&.{ .{ .title = "a0" }, .{ .title = "a1" } }, 1) });
    const b = try sc.add_window(.{ .id = sc.new_id(), .sandbox = .controls, .tree = try sc.new_pane(&.{ .{ .title = "b0" }, .{ .title = "b1" } }, 0) });
    try merge_window(&sc, a, b, b.tree.pane, 1);
    try testing.expectEqual(@as(usize, 1), sc.windows.items.len);
    try testing.expectEqual(@as(usize, 4), b.tree.pane.tabs.len());
    try testing.expectEqualStrings("b0", b.tree.pane.tabs.items.items[0].title);
    try testing.expectEqualStrings("a0", b.tree.pane.tabs.items.items[1].title);
    try testing.expectEqualStrings("a1", b.tree.pane.tabs.items.items[2].title);
    try testing.expectEqualStrings("b1", b.tree.pane.tabs.items.items[3].title);
    try testing.expectEqualStrings("a1", Scene.active_tab(b).title);
    try testing.expect(b.focused);
    // One tab merges as a drop of that tab, at the end for a gap past the end.
    const c = try sc.add_window(.{ .id = sc.new_id(), .sandbox = .controls, .tree = try sc.new_pane(&.{.{ .title = "c0" }}, 0) });
    try merge_window(&sc, c, b, b.tree.pane, 99);
    try testing.expectEqual(@as(usize, 5), b.tree.pane.tabs.len());
    try testing.expectEqualStrings("c0", Scene.active_tab(b).title);
    // A window with two panes does not merge.
    const d = try sc.add_window(.{ .id = sc.new_id(), .sandbox = .controls, .tree = try sc.new_pane(&.{ .{ .title = "d0" }, .{ .title = "d1" } }, 0) });
    try split_tab(&sc, d, d.tree.pane, 1, d, d.tree.pane, .right);
    try merge_window(&sc, d, b, b.tree.pane, 0);
    try testing.expectEqual(@as(usize, 2), sc.windows.items.len);
    try testing.expectEqual(@as(usize, 5), b.tree.pane.tabs.len());
}

test "move_tab: along the pane, and into another window; detach_tab: a new window with the size of before" {
    var sc: Scene = .init(testing.allocator);
    defer sc.deinit();
    const a = try sc.add_window(.{ .id = sc.new_id(), .w = 300, .h = 200, .maximized = true, .sandbox = .controls, .tree = try sc.new_pane(&.{ .{ .title = "a0" }, .{ .title = "a1" }, .{ .title = "a2" } }, 0) });
    const b = try sc.add_window(.{ .id = sc.new_id(), .sandbox = .controls, .tree = try sc.new_pane(&.{.{ .title = "b0" }}, 0) });
    // a0 to the gap after a1: a1 a0 a2, a0 active.
    try move_tab(&sc, a, a.tree.pane, 0, a, a.tree.pane, 2);
    try testing.expectEqualStrings("a1", a.tree.pane.tabs.items.items[0].title);
    try testing.expectEqualStrings("a0", a.tree.pane.tabs.items.items[1].title);
    try testing.expectEqual(@as(usize, 1), a.tree.pane.tabs.active);
    // The gap after itself: nothing changes.
    try move_tab(&sc, a, a.tree.pane, 1, a, a.tree.pane, 2);
    try testing.expectEqualStrings("a0", a.tree.pane.tabs.items.items[1].title);
    // a2 into b, before b0.
    try move_tab(&sc, a, a.tree.pane, 2, b, b.tree.pane, 0);
    try testing.expectEqual(@as(usize, 2), a.tree.pane.tabs.len());
    try testing.expectEqualStrings("a2", b.tree.pane.tabs.items.items[0].title);
    try testing.expectEqual(@as(usize, 0), b.tree.pane.tabs.active);
    try testing.expect(b.focused);
    // a1 to a window of its own: the size of a, not maximized.
    try detach_tab(&sc, a, a.tree.pane, 0, .{ .x = 10, .y = 20 });
    try testing.expectEqual(@as(usize, 3), sc.windows.items.len);
    const nw = sc.windows.items[2];
    try testing.expectEqualStrings("a1", Scene.active_tab(nw).title);
    try testing.expectEqual(@as(i32, 300), nw.w);
    try testing.expect(!nw.maximized);
    try testing.expect(nw.focused);
    try testing.expectEqual(scene_zig.Sandbox.controls, nw.sandbox);
    try testing.expectEqualStrings("a0", Scene.active_tab(a).title);
}
