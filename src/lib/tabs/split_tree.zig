//! The panes of a host window, without Wayland objects: a tree of panes, as
//! the split tree of Ghostty (src/datastruct/split_tree.zig there). A node
//! is a pane (its tabs and the active one, a tabs.Tabs) or a split of two
//! nodes, side by side (`horizontal`: `left` at the left) or one above the
//! other (`vertical`: `left` above), with the share `ratio` of the first
//! node. A split at a pane puts a new pane on one side of its place; the
//! removal of a pane gives its place to its sibling. Each pane shows the
//! client of its active tab. Refer to FEATURES.md HW14 to HW20.
//!
//! host.zig of kwm keeps a `Tree(*Window)` for each host window and applies
//! the rules below; the playground draws a `Tree(scene.Tab)` with the same
//! functions. proofs/host-panes/ is a model of this file. `zig build test`
//! runs the tests below.

const std = @import("std");
const testing = std.testing;
const mem = std.mem;

const tabs_zig = @import("../tabs.zig");


// Logical pixels.

/// The band between the two sides of a split (HW15).
pub const split_width = 4;
/// The share of a pane that a dropped tab takes (HW18).
pub const ratio = 0.5;
/// A drop this far (percent of the width or the height of the pane) from
/// an edge splits the pane at that edge; nearer the center, the tab joins
/// the tabs of the pane (HW18). 50: every drop splits (Ghostty).
pub const zone = 30;
/// The least size of a side of a split (HW15).
pub const min_size = 40;


pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };

pub const Layout = enum { horizontal, vertical };

pub const Direction = enum { left, right, up, down, center };


/// The layout of a split that a drop in `direction` makes: side by side
/// for the left and the right, one above the other for up and down.
pub fn layout_of(direction: Direction) Layout {
    return if (direction == .left or direction == .right) .horizontal else .vertical;
}


/// True when the new pane of a drop in `direction` is the first node of the
/// split: at the left, or above.
pub fn first_of(direction: Direction) bool {
    return direction == .left or direction == .up;
}


/// The tree of panes of a host window. `T` is the tab: the window of kwm,
/// or the tab of the playground. The nodes and the panes are in memory of
/// the allocator that `init`, `split` and `remove` take (the same one each
/// time): `deinit` frees them.
pub fn Tree(comptime T: type) type {
    return struct {
        pub const Tabs = tabs_zig.Tabs(T);

        /// A pane: its tabs, and the active one. The pointer to a pane stays
        /// valid until the pane leaves the tree.
        pub const Pane = struct {
            id: u32,
            tabs: Tabs = .{},

            /// The tab that shows. null: no tabs (the pane goes).
            pub fn active_tab(self: *const Pane) ?T {
                return self.tabs.active_item();
            }
        };

        /// A split: two nodes, and the share `ratio` of `left`.
        pub const Split = struct {
            id: u32,
            layout: Layout,
            ratio: f64,
            left: *Node,
            right: *Node,
        };

        pub const Node = union(enum) {
            pane: *Pane,
            split: Split,

            pub fn id(self: *const Node) u32 {
                return switch (self.*) {
                    .pane => |p| p.id,
                    .split => |s| s.id,
                };
            }
        };

        /// The place of a pane in the host window.
        pub const Slot = struct {
            pane: *Pane,
            rect: Rect,
        };

        /// The band between the two sides of a split, and the place of the
        /// whole split (`box`).
        pub const Band = struct {
            split: *Node,
            layout: Layout,
            rect: Rect,
            box: Rect,
        };

        /// A tree of one pane, `pane_id`, with `tabs` and the active tab
        /// `active` (at most the last one).
        pub fn init(gpa: mem.Allocator, pane_id: u32, tabs: []const T, active: usize) !*Node {
            const pane = try gpa.create(Pane);
            errdefer gpa.destroy(pane);
            pane.* = .{ .id = pane_id };
            errdefer pane.tabs.deinit(gpa);
            try pane.tabs.items.appendSlice(gpa, tabs);
            pane.tabs.active = if (tabs.len == 0) 0 else @min(active, tabs.len - 1);
            const node = try gpa.create(Node);
            node.* = .{ .pane = pane };
            return node;
        }

        /// Free the tree at `node`: its nodes, its panes and their lists
        /// of tabs.
        pub fn deinit(gpa: mem.Allocator, node: *Node) void {
            switch (node.*) {
                .pane => |p| {
                    p.tabs.deinit(gpa);
                    gpa.destroy(p);
                },
                .split => |s| {
                    deinit(gpa, s.left);
                    deinit(gpa, s.right);
                },
            }
            gpa.destroy(node);
        }

        /// The places of the panes of `node` in `r`, with a band of `gap`
        /// between the two sides of a split: the first side gets
        /// round(ratio × (size − gap)), the band the next `gap`, the second
        /// side the rest (HW15). The panes come from the left or the top,
        /// the bands in the order of the splits from the root.
        pub fn slots(node: *Node, r: Rect, gap: i32, panes: *std.ArrayListUnmanaged(Slot), bands: *std.ArrayListUnmanaged(Band), gpa: mem.Allocator) !void {
            switch (node.*) {
                .pane => |p| try panes.append(gpa, .{ .pane = p, .rect = r }),
                .split => |s| {
                    if (s.layout == .horizontal) {
                        const lw = first_size(r.w, gap, s.ratio);
                        try slots(s.left, .{ .x = r.x, .y = r.y, .w = lw, .h = r.h }, gap, panes, bands, gpa);
                        try bands.append(gpa, .{ .split = node, .layout = s.layout, .rect = .{ .x = r.x + lw, .y = r.y, .w = gap, .h = r.h }, .box = r });
                        try slots(s.right, .{ .x = r.x + lw + gap, .y = r.y, .w = @max(0, r.w - lw - gap), .h = r.h }, gap, panes, bands, gpa);
                    } else {
                        const lh = first_size(r.h, gap, s.ratio);
                        try slots(s.left, .{ .x = r.x, .y = r.y, .w = r.w, .h = lh }, gap, panes, bands, gpa);
                        try bands.append(gpa, .{ .split = node, .layout = s.layout, .rect = .{ .x = r.x, .y = r.y + lh, .w = r.w, .h = gap }, .box = r });
                        try slots(s.right, .{ .x = r.x, .y = r.y + lh + gap, .w = r.w, .h = @max(0, r.h - lh - gap) }, gap, panes, bands, gpa);
                    }
                },
            }
        }

        /// Divide the pane at `node`: a new pane `pane_id` with `tabs` (the
        /// active one `active`) takes the side `direction` of its place,
        /// `share` of it. `node` becomes the split `split_id`; the pane of
        /// before moves to a new node, and keeps its pointer. Returns the
        /// new pane (HW18).
        pub fn split(gpa: mem.Allocator, node: *Node, direction: Direction, share: f64, split_id: u32, pane_id: u32, tabs: []const T, active: usize) !*Pane {
            std.debug.assert(node.* == .pane);
            std.debug.assert(direction != .center);
            const old = try gpa.create(Node);
            errdefer gpa.destroy(old);
            old.* = node.*;
            const added = try init(gpa, pane_id, tabs, active);
            const first = first_of(direction);
            node.* = .{ .split = .{
                .id = split_id,
                .layout = layout_of(direction),
                .ratio = if (first) share else 1 - share,
                .left = if (first) added else old,
                .right = if (first) old else added,
            } };
            return added.pane;
        }

        /// Remove the pane `pane_id` from the tree at `root`: its sibling
        /// takes the place of their split, and the pane goes with its list
        /// of tabs (HW19). False: it was the only pane (the tree stays, with
        /// that pane). The other panes keep their pointers.
        pub fn remove(gpa: mem.Allocator, root: *Node, pane_id: u32) bool {
            switch (root.*) {
                .pane => |p| return p.id != pane_id,
                .split => |s| {
                    const gone: ?*Node = if (s.left.* == .pane and s.left.pane.id == pane_id) s.left
                        else if (s.right.* == .pane and s.right.pane.id == pane_id) s.right
                        else null;
                    if (gone) |g| {
                        const other = if (g == s.left) s.right else s.left;
                        root.* = other.*;
                        g.pane.tabs.deinit(gpa);
                        gpa.destroy(g.pane);
                        gpa.destroy(g);
                        gpa.destroy(other);
                        return true;
                    }
                    return remove(gpa, s.left, pane_id) and remove(gpa, s.right, pane_id);
                },
            }
        }

        /// The sibling of the pane `pane_id`: the other node of their split,
        /// which takes the place of the split when the pane goes (HW19).
        /// null: the pane is the root, or not in the tree.
        pub fn sibling(root: *Node, pane_id: u32) ?*Node {
            switch (root.*) {
                .pane => return null,
                .split => |s| {
                    if (s.left.* == .pane and s.left.pane.id == pane_id) return s.right;
                    if (s.right.* == .pane and s.right.pane.id == pane_id) return s.left;
                    return sibling(s.left, pane_id) orelse sibling(s.right, pane_id);
                },
            }
        }

        /// The pane with the id `id` in `node`.
        pub fn find_pane(node: *Node, id: u32) ?*Pane {
            switch (node.*) {
                .pane => |p| return if (p.id == id) p else null,
                .split => |s| return find_pane(s.left, id) orelse find_pane(s.right, id),
            }
        }

        /// The node (a pane or a split) with the id `id` in `node`.
        pub fn find_node(node: *Node, id: u32) ?*Node {
            if (node.id() == id) return node;
            return switch (node.*) {
                .pane => null,
                .split => |s| find_node(s.left, id) orelse find_node(s.right, id),
            };
        }

        /// The pane of `node` that has the tab `item`.
        pub fn pane_of(node: *Node, item: T) ?*Pane {
            switch (node.*) {
                .pane => |p| return if (p.tabs.index_of(item) != null) p else null,
                .split => |s| return pane_of(s.left, item) orelse pane_of(s.right, item),
            }
        }

        /// The panes of `node`, from the left or the top.
        pub fn leaves(node: *Node, out: *std.ArrayListUnmanaged(*Pane), gpa: mem.Allocator) !void {
            switch (node.*) {
                .pane => |p| try out.append(gpa, p),
                .split => |s| {
                    try leaves(s.left, out, gpa);
                    try leaves(s.right, out, gpa);
                },
            }
        }

        pub fn pane_count(node: *const Node) usize {
            return switch (node.*) {
                .pane => 1,
                .split => |s| pane_count(s.left) + pane_count(s.right),
            };
        }

        /// The count of tabs of all the panes of `node`.
        pub fn tab_count(node: *const Node) usize {
            return switch (node.*) {
                .pane => |p| p.tabs.len(),
                .split => |s| tab_count(s.left) + tab_count(s.right),
            };
        }

        /// The pane `index` among the leaves of `node`, or the last one.
        pub fn pane_at(node: *Node, index: usize) *Pane {
            var i = index;
            return pane_at_inner(node, &i) orelse last_pane(node);
        }

        fn pane_at_inner(node: *Node, i: *usize) ?*Pane {
            switch (node.*) {
                .pane => |p| {
                    if (i.* == 0) return p;
                    i.* -= 1;
                    return null;
                },
                .split => |s| return pane_at_inner(s.left, i) orelse pane_at_inner(s.right, i),
            }
        }

        /// The first pane: at the left, or at the top.
        pub fn first_pane(node: *Node) *Pane {
            return switch (node.*) {
                .pane => |p| p,
                .split => |s| first_pane(s.left),
            };
        }

        pub fn last_pane(node: *Node) *Pane {
            return switch (node.*) {
                .pane => |p| p,
                .split => |s| last_pane(s.right),
            };
        }

        /// The index of the pane `pane` among the leaves of `node`.
        pub fn pane_index(node: *const Node, pane: *const Pane) ?usize {
            var i: usize = 0;
            return if (pane_index_inner(node, pane, &i)) i else null;
        }

        fn pane_index_inner(node: *const Node, pane: *const Pane, i: *usize) bool {
            switch (node.*) {
                .pane => |p| {
                    if (p == pane) return true;
                    i.* += 1;
                    return false;
                },
                .split => |s| return pane_index_inner(s.left, pane, i) or pane_index_inner(s.right, pane, i),
            }
        }
    };
}


/// The step of focus_iter through the panes (HW25): from the pane `index`
/// of `count` panes (in the order of `leaves`), the next pane forward, the
/// previous pane backward. null: past the last pane forward, or the first
/// pane backward; then the focus goes to the next or the previous window.
pub fn pane_step(index: usize, count: usize, forward: bool) ?usize {
    if (forward) return if (index + 1 < count) index + 1 else null;
    return if (index == 0) null else index - 1;
}


/// The pane of a window of `count` panes (one at least) that a step of
/// focus_iter into it focuses (HW25): the first pane forward, the last pane
/// backward.
pub fn pane_entry(count: usize, forward: bool) usize {
    return if (forward) 0 else count - 1;
}


/// True when the place `slot` of a pane is in the top row of the place
/// `place` of its host window: its row of tabs is in the title bar of the
/// host window (HW16).
pub fn top_row(slot: Rect, place: Rect) bool {
    return slot.y == place.y;
}


/// True when the row of tabs of a pane is inside its place, at its top: the
/// host window is tiled (its title bar is inside its place), the pane is
/// below the top row, or the host window is maximized (HW16, HW20). Else
/// the row is above the place, as the title bar of a floating window.
pub fn row_inside(tiled: bool, top: bool, maximized: bool) bool {
    return tiled or !top or maximized;
}


/// True when a window of a host window with `panes` panes has a row of
/// tabs of its own (HW16, HW20): the title bars are on (`title_bar`), the
/// window has server side decorations and is not fullscreen, the host
/// window has more than one pane, and the row is not in the bar: the bar
/// shows the rows of the panes of the top row (`top`) of a maximized host
/// window (`maximized`, also one that fills the output).
pub fn pane_has_row(title_bar: bool, ssd: bool, fullscreen: bool, panes: usize, top: bool, maximized: bool) bool {
    return title_bar and ssd and !fullscreen and panes > 1 and !(top and maximized);
}


/// A span of the title area of the bar, in physical pixels: from `x0` to
/// `x1`.
pub const Span = struct { x0: i32, x1: i32 };

/// The row of a pane of the top row of a maximized host window in the title
/// area of the bar (HW20): `span` is the part of the title area above the
/// pane (empty, `x1` = `x0`, when no part of the pane is below the title
/// area); `band` is the band at the left of the row, above the band between
/// the pane and the pane before it (null for the first pane, or when that
/// band is not all below the title area); `tag` is true for the first row
/// that shows: the tag of the sandbox goes there.
pub const BarRow = struct { span: Span, band: ?Span, tag: bool };

/// The rows of the panes of the top row of a maximized host window in the
/// title area of the bar, from `start` to `end` (HW20): `panes` are the
/// spans of the places of the panes in their order, in the coordinates of
/// the title area. Each row is the part of the title area above its pane,
/// so the rows and the bands between them line up with the panes below.
pub fn bar_rows(panes: []const Span, rows: []BarRow, start: i32, end: i32) void {
    std.debug.assert(rows.len == panes.len);
    var tag = true;
    for (panes, rows, 0..) |pane, *row, i| {
        const x0 = std.math.clamp(pane.x0, start, @max(start, end));
        const x1 = std.math.clamp(pane.x1, x0, @max(x0, end));
        const band: ?Span = if (i == 0) null else blk: {
            const b: Span = .{ .x0 = panes[i - 1].x1, .x1 = pane.x0 };
            break :blk if (b.x1 > b.x0 and b.x0 >= start and b.x1 <= end) b else null;
        };
        const shows = x1 > x0;
        row.* = .{ .span = .{ .x0 = x0, .x1 = x1 }, .band = band, .tag = tag and shows };
        if (shows) tag = false;
    }
}


/// The border of a host window with panes (HW15), as a border of its
/// window in the layout, which shows in its pane at `shown` while the host
/// window has the place `place`: the border goes around the place and the
/// title bar of `above` pixels above it (a floating host window), with the
/// row of `row` pixels of the window at the top of the pane (`inset` of
/// them inside it). `width` and `height` are the size of a window with a
/// title bar of `top` that the border surrounds, and (`dx`, `dy`) the
/// offset of that window from the window.
pub const HostFrame = struct { width: i32, height: i32, top: i32, dx: i32, dy: i32 };

pub fn host_frame(place: Rect, shown: Rect, above: i32, row: i32, inset: i32) HostFrame {
    return .{
        .width = place.w,
        .height = place.h + above - row,
        .top = row,
        .dx = place.x - shown.x,
        .dy = place.y - above + row - shown.y - inset,
    };
}


/// The place of the band `band` of a split of `layout`, as a decoration of
/// the window whose client is at (`node_x`, `node_y`): between two panes of
/// the top row (the band at `place_y`, the top of the place of the host
/// window), the band of a horizontal split goes up through the title bar
/// of `above` pixels above the place (HW15).
pub fn band_place(band: Rect, layout: Layout, place_y: i32, above: i32, node_x: i32, node_y: i32) Rect {
    const through: i32 = if (layout == .horizontal and band.y == place_y) above else 0;
    return .{ .x = band.x - node_x, .y = band.y - through - node_y, .w = band.w, .h = band.h + through };
}


/// The size of the first side of a split of `size` with a band of `gap`:
/// round(ratio × (size − gap)), at least 0.
pub fn first_size(size: i32, gap: i32, share: f64) i32 {
    return @max(0, round(@as(f64, @floatFromInt(size - gap)) * share));
}


fn round(v: f64) i32 {
    return @intFromFloat(@round(v));
}


/// Where a drop at (`x`, `y`) in a pane of `w` x `h` goes: the nearest edge
/// (calcDropDirection of the surface of Ghostty), or the center when the
/// point is `zone_percent` percent or more from every edge (HW18). On a
/// tie, the left and the right come before the top and the bottom.
pub fn drop_direction(x: i32, y: i32, w: i32, h: i32, zone_percent: i32) Direction {
    if (w <= 0 or h <= 0) return .center;
    const l = @as(f64, @floatFromInt(x)) / @as(f64, @floatFromInt(w));
    const t = @as(f64, @floatFromInt(y)) / @as(f64, @floatFromInt(h));
    const r = 1 - l;
    const b = 1 - t;
    const min = @min(@min(l, t), @min(r, b));
    if (min * 100 >= @as(f64, @floatFromInt(zone_percent))) return .center;
    if (min == l) return .left;
    if (min == r) return .right;
    if (min == t) return .up;
    return .down;
}


/// The part of a pane of `w` x `h` that a drop in `direction` gives the
/// dropped tab, for the overlay (HW18). The center: the whole pane.
pub fn drop_part(direction: Direction, w: i32, h: i32, share: f64) Rect {
    const pw = round(@as(f64, @floatFromInt(w)) * share);
    const ph = round(@as(f64, @floatFromInt(h)) * share);
    return switch (direction) {
        .left => .{ .x = 0, .y = 0, .w = pw, .h = h },
        .right => .{ .x = w - pw, .y = 0, .w = pw, .h = h },
        .up => .{ .x = 0, .y = 0, .w = w, .h = ph },
        .down => .{ .x = 0, .y = h - ph, .w = w, .h = ph },
        .center => .{ .x = 0, .y = 0, .w = w, .h = h },
    };
}


pub const Part = enum { face, highlight, shadow };
pub const Fill = struct { part: Part, x: i32, y: i32, w: i32, h: i32 };

/// The fills of the band of a split of `w` x `h` at (0, 0), with a unit of
/// `u` pixels: an etched line (the sunken line of Windows, "Official
/// Guidelines", chapter 14: one unit of shadow, then one unit of highlight)
/// in the middle of the band, with the face on each side of it (one unit
/// each in a band of 4). The band of a horizontal split (the panes side by
/// side) has the line along its height; the band of a vertical split along
/// its width (HW15).
pub fn band_fills(layout: Layout, w: i32, h: i32, u: i32) [3]Fill {
    if (layout == .horizontal) {
        const x = @divFloor(w - 2 * u, 2);
        return .{
            .{ .part = .face, .x = 0, .y = 0, .w = w, .h = h },
            .{ .part = .shadow, .x = x, .y = 0, .w = u, .h = h },
            .{ .part = .highlight, .x = x + u, .y = 0, .w = u, .h = h },
        };
    }
    const y = @divFloor(h - 2 * u, 2);
    return .{
        .{ .part = .face, .x = 0, .y = 0, .w = w, .h = h },
        .{ .part = .shadow, .x = 0, .y = y, .w = w, .h = u },
        .{ .part = .highlight, .x = 0, .y = y + u, .w = w, .h = u },
    };
}


/// The ratio of a split after a drag of its band to `pos` (pixels from the
/// start of the split along its axis), of `size` pixels with a band of
/// `gap`; each side keeps `min` pixels (HW15).
pub fn ratio_at(pos: i32, size: i32, gap: i32, min: i32) f64 {
    const avail = size - gap;
    if (avail <= 0) return 0.5;
    const a: f64 = @floatFromInt(avail);
    const m: f64 = @floatFromInt(min);
    const lo = @min(0.5, m / a);
    const hi = @max(0.5, 1 - m / a);
    const want = (@as(f64, @floatFromInt(pos)) - @as(f64, @floatFromInt(gap)) / 2) / a;
    return @max(lo, @min(hi, want));
}


// The tests.

const TestTree = Tree(u32);

test "slots: the panes of a tree, with the bands between them; a split and the removals" {
    const gpa = testing.allocator;
    const root = try TestTree.init(gpa, 1, &.{10}, 0);
    defer TestTree.deinit(gpa, root);
    const a = root.pane;
    const b = try TestTree.split(gpa, root, .right, 0.5, 2, 3, &.{20}, 0);
    try testing.expect(root.* == .split);
    try testing.expectEqual(Layout.horizontal, root.split.layout);
    // The pane of before keeps its pointer, in the left node.
    try testing.expect(root.split.left.pane == a);
    try testing.expect(root.split.right.pane == b);
    try testing.expectEqual(@as(?u32, 10), a.active_tab());
    try testing.expectEqual(@as(?u32, 20), b.active_tab());
    // The right pane above and below.
    const c = try TestTree.split(gpa, root.split.right, .down, 0.25, 4, 5, &.{ 30, 31 }, 1);
    try testing.expectEqual(@as(f64, 0.75), root.split.right.split.ratio);
    try testing.expect(root.split.right.split.right.pane == c);
    try testing.expectEqual(@as(?u32, 31), c.active_tab());
    try testing.expectEqual(@as(usize, 3), TestTree.pane_count(root));
    try testing.expectEqual(@as(usize, 4), TestTree.tab_count(root));
    try testing.expect(TestTree.pane_of(root, 30) == c);
    try testing.expect(TestTree.pane_of(root, 99) == null);
    try testing.expect(TestTree.find_pane(root, 3) == b);
    try testing.expect(TestTree.find_node(root, 4) == root.split.right);
    try testing.expect(TestTree.first_pane(root) == a);
    try testing.expect(TestTree.last_pane(root) == c);
    try testing.expectEqual(@as(?usize, 1), TestTree.pane_index(root, b));
    try testing.expect(TestTree.pane_at(root, 2) == c);
    try testing.expect(TestTree.pane_at(root, 9) == c);

    var panes: std.ArrayListUnmanaged(TestTree.Slot) = .empty;
    defer panes.deinit(gpa);
    var bands: std.ArrayListUnmanaged(TestTree.Band) = .empty;
    defer bands.deinit(gpa);
    try TestTree.slots(root, .{ .x = 0, .y = 0, .w = 104, .h = 84 }, 4, &panes, &bands, gpa);
    try testing.expectEqual(@as(usize, 3), panes.items.len);
    try testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 50, .h = 84 }, panes.items[0].rect);
    try testing.expectEqual(Rect{ .x = 54, .y = 0, .w = 50, .h = 60 }, panes.items[1].rect);
    try testing.expectEqual(Rect{ .x = 54, .y = 64, .w = 50, .h = 20 }, panes.items[2].rect);
    try testing.expectEqual(@as(usize, 2), bands.items.len);
    try testing.expectEqual(Rect{ .x = 50, .y = 0, .w = 4, .h = 84 }, bands.items[0].rect);
    try testing.expectEqual(Rect{ .x = 54, .y = 60, .w = 50, .h = 4 }, bands.items[1].rect);

    // The sibling of b is c, the sibling of a is the split of b and c.
    try testing.expect(TestTree.sibling(root, b.id).?.pane == c);
    try testing.expect(TestTree.sibling(root, a.id) == root.split.right);
    try testing.expect(TestTree.sibling(root, 99) == null);
    // The removal of b gives its place to c; the removal of c leaves a.
    try testing.expect(TestTree.remove(gpa, root, b.id));
    try testing.expect(root.split.right.pane == c);
    try testing.expectEqual(@as(usize, 2), TestTree.pane_count(root));
    try testing.expect(TestTree.remove(gpa, root, c.id));
    try testing.expect(root.* == .pane);
    try testing.expect(root.pane == a);
    try testing.expect(TestTree.sibling(root, a.id) == null);
    try testing.expect(!TestTree.remove(gpa, root, a.id));
    try testing.expect(root.pane == a);
}

test "split: a new pane at the left or above is the first node" {
    const gpa = testing.allocator;
    const root = try TestTree.init(gpa, 1, &.{10}, 0);
    defer TestTree.deinit(gpa, root);
    const added = try TestTree.split(gpa, root, .up, 0.3, 2, 3, &.{20}, 0);
    try testing.expectEqual(Layout.vertical, root.split.layout);
    try testing.expect(root.split.left.pane == added);
    try testing.expectEqual(@as(f64, 0.3), root.split.ratio);
    var leaves: std.ArrayListUnmanaged(*TestTree.Pane) = .empty;
    defer leaves.deinit(gpa);
    try TestTree.leaves(root, &leaves, gpa);
    try testing.expectEqual(@as(usize, 2), leaves.items.len);
    try testing.expect(leaves.items[0] == added);
}

test "pane_step and pane_entry: the focus through the panes (HW25)" {
    // The next pane of three, none past the last; the previous pane, none
    // before the first. One pane: no step.
    try testing.expectEqual(@as(?usize, 1), pane_step(0, 3, true));
    try testing.expectEqual(@as(?usize, null), pane_step(2, 3, true));
    try testing.expectEqual(@as(?usize, 1), pane_step(2, 3, false));
    try testing.expectEqual(@as(?usize, null), pane_step(0, 3, false));
    try testing.expectEqual(@as(?usize, null), pane_step(0, 1, true));
    try testing.expectEqual(@as(?usize, null), pane_step(0, 1, false));
    // Into a window: the first pane forward, the last pane backward.
    try testing.expectEqual(@as(usize, 0), pane_entry(3, true));
    try testing.expectEqual(@as(usize, 2), pane_entry(3, false));
    try testing.expectEqual(@as(usize, 0), pane_entry(1, false));
}

test "drop_direction: the nearest edge, or the center" {
    try testing.expectEqual(Direction.left, drop_direction(10, 50, 100, 100, 30));
    try testing.expectEqual(Direction.right, drop_direction(90, 50, 100, 100, 30));
    try testing.expectEqual(Direction.up, drop_direction(50, 10, 100, 100, 30));
    try testing.expectEqual(Direction.down, drop_direction(50, 90, 100, 100, 30));
    try testing.expectEqual(Direction.center, drop_direction(50, 50, 100, 100, 30));
    try testing.expectEqual(Direction.center, drop_direction(30, 40, 100, 100, 30));
    // Every drop splits with a zone of 50.
    try testing.expectEqual(Direction.left, drop_direction(49, 50, 100, 100, 50));
    // A tie: the left before the top.
    try testing.expectEqual(Direction.left, drop_direction(10, 10, 100, 100, 30));
    try testing.expectEqual(Direction.center, drop_direction(1, 1, 0, 0, 30));
}

test "first_size, drop_part, band_fills and ratio_at" {
    try testing.expectEqual(@as(i32, 50), first_size(104, 4, 0.5));
    try testing.expectEqual(@as(i32, 0), first_size(2, 4, 0.5));
    try testing.expectEqual(Rect{ .x = 60, .y = 0, .w = 40, .h = 50 }, drop_part(.right, 100, 50, 0.4));
    try testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 100, .h = 25 }, drop_part(.up, 100, 50, 0.5));
    try testing.expectEqual(Rect{ .x = 0, .y = 25, .w = 100, .h = 25 }, drop_part(.down, 100, 50, 0.5));
    try testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 100, .h = 50 }, drop_part(.center, 100, 50, 0.5));
    // The etched line in the middle: the face, the shadow at 1, the
    // highlight at 2, the face.
    const fills = band_fills(.horizontal, 4, 10, 1);
    try testing.expectEqual(Fill{ .part = .face, .x = 0, .y = 0, .w = 4, .h = 10 }, fills[0]);
    try testing.expectEqual(Fill{ .part = .shadow, .x = 1, .y = 0, .w = 1, .h = 10 }, fills[1]);
    try testing.expectEqual(Fill{ .part = .highlight, .x = 2, .y = 0, .w = 1, .h = 10 }, fills[2]);
    const v = band_fills(.vertical, 10, 4, 1);
    try testing.expectEqual(@as(i32, 1), v[1].y);
    try testing.expectEqual(@as(i32, 2), v[2].y);
    // At scale 2 the band is 8 pixels: 2 of face, 2 of shadow, 2 of
    // highlight, 2 of face.
    const s2 = band_fills(.horizontal, 8, 10, 2);
    try testing.expectEqual(@as(i32, 2), s2[1].x);
    try testing.expectEqual(@as(i32, 4), s2[2].x);
    try testing.expectEqual(@as(f64, 0.5), ratio_at(52, 104, 4, 40));
    // Each side keeps 40: 40 / 100.
    try testing.expectEqual(@as(f64, 0.4), ratio_at(0, 104, 4, 40));
    try testing.expectEqual(@as(f64, 0.6), ratio_at(200, 104, 4, 40));
    try testing.expectEqual(@as(f64, 0.5), ratio_at(5, 3, 4, 40));
    // A split too small for the minimum on both sides: the middle.
    try testing.expectEqual(@as(f64, 0.5), ratio_at(10, 64, 4, 40));
}

test "top_row, row_inside and pane_has_row: where the row of a pane is" {
    const place: Rect = .{ .x = 10, .y = 20, .w = 200, .h = 100 };
    try testing.expect(top_row(.{ .x = 10, .y = 20, .w = 98, .h = 100 }, place));
    try testing.expect(!top_row(.{ .x = 10, .y = 72, .w = 98, .h = 48 }, place));
    // A tiled host window: inside. A floating one: above in the top row,
    // inside below it. A maximized one: inside everywhere.
    try testing.expect(row_inside(true, true, false));
    try testing.expect(!row_inside(false, true, false));
    try testing.expect(row_inside(false, false, false));
    try testing.expect(row_inside(false, true, true));
    try testing.expect(pane_has_row(true, true, false, 2, true, false));
    try testing.expect(!pane_has_row(true, true, false, 1, true, false));
    try testing.expect(!pane_has_row(false, true, false, 2, true, false));
    try testing.expect(!pane_has_row(true, false, false, 2, true, false));
    try testing.expect(!pane_has_row(true, true, true, 2, true, false));
    // A maximized host window: the rows of the top row are in the bar, a
    // pane below the top row keeps its row (HW20).
    try testing.expect(!pane_has_row(true, true, false, 2, true, true));
    try testing.expect(pane_has_row(true, true, false, 2, false, true));
}

test "bar_rows: the rows of the panes line up with the panes below the title area (HW20)" {
    var rows: [2]BarRow = undefined;
    // Two panes of 300 and 100 with a band of 4 between them; the title
    // area from 50 (after the tags) to 380 (before the widgets).
    bar_rows(&.{ .{ .x0 = 0, .x1 = 300 }, .{ .x0 = 304, .x1 = 404 } }, &rows, 50, 380);
    try testing.expectEqual(BarRow{ .span = .{ .x0 = 50, .x1 = 300 }, .band = null, .tag = true }, rows[0]);
    try testing.expectEqual(BarRow{ .span = .{ .x0 = 304, .x1 = 380 }, .band = .{ .x0 = 300, .x1 = 304 }, .tag = false }, rows[1]);
    // One pane: the whole title area.
    var one: [1]BarRow = undefined;
    bar_rows(&.{.{ .x0 = 3, .x1 = 637 }}, &one, 50, 380);
    try testing.expectEqual(BarRow{ .span = .{ .x0 = 50, .x1 = 380 }, .band = null, .tag = true }, one[0]);
}

test "bar_rows: a pane that is not below the title area has no row, and the tag goes to the next row (HW20)" {
    var rows: [3]BarRow = undefined;
    // The first pane is below the tags only; the band after it too.
    bar_rows(&.{ .{ .x0 = 0, .x1 = 40 }, .{ .x0 = 44, .x1 = 200 }, .{ .x0 = 204, .x1 = 640 } }, &rows, 50, 600);
    try testing.expectEqual(BarRow{ .span = .{ .x0 = 50, .x1 = 50 }, .band = null, .tag = false }, rows[0]);
    try testing.expectEqual(BarRow{ .span = .{ .x0 = 50, .x1 = 200 }, .band = null, .tag = true }, rows[1]);
    try testing.expectEqual(BarRow{ .span = .{ .x0 = 204, .x1 = 600 }, .band = .{ .x0 = 200, .x1 = 204 }, .tag = false }, rows[2]);
    // The last pane is below the widgets only: no row, and no band.
    bar_rows(&.{ .{ .x0 = 0, .x1 = 300 }, .{ .x0 = 304, .x1 = 500 }, .{ .x0 = 504, .x1 = 640 } }, &rows, 50, 480);
    try testing.expectEqual(Span{ .x0 = 304, .x1 = 480 }, rows[1].span);
    try testing.expectEqual(Span{ .x0 = 480, .x1 = 480 }, rows[2].span);
    try testing.expectEqual(@as(?Span, null), rows[2].band);
    // No title area: no row shows.
    bar_rows(&.{ .{ .x0 = 0, .x1 = 300 }, .{ .x0 = 304, .x1 = 500 }, .{ .x0 = 504, .x1 = 640 } }, &rows, 100, 100);
    for (rows) |row| try testing.expect(row.span.x1 == row.span.x0 and !row.tag);
}

test "host_frame: the border around the place, from the pane of the window in the layout" {
    const place: Rect = .{ .x = 100, .y = 50, .w = 400, .h = 300 };
    // A tiled host window (the rows inside, 23 px): the window in the top
    // row at the left: no offset; a window of 23 less, below a title of 23.
    const left = host_frame(place, .{ .x = 100, .y = 50, .w = 198, .h = 300 }, 0, 23, 23);
    try testing.expectEqual(HostFrame{ .width = 400, .height = 277, .top = 23, .dx = 0, .dy = 0 }, left);
    // The window in a lower pane of the right side: the border starts above
    // and left of its pane.
    const lower = host_frame(place, .{ .x = 302, .y = 202, .w = 198, .h = 148 }, 0, 23, 23);
    try testing.expectEqual(HostFrame{ .width = 400, .height = 277, .top = 23, .dx = -202, .dy = -152 }, lower);
    // A floating host window: the title bar is above the place; the rows of
    // the top row too (no inset), the row of a lower pane inside.
    const top = host_frame(place, .{ .x = 100, .y = 50, .w = 198, .h = 300 }, 23, 23, 0);
    try testing.expectEqual(HostFrame{ .width = 400, .height = 300, .top = 23, .dx = 0, .dy = 0 }, top);
    const low = host_frame(place, .{ .x = 302, .y = 202, .w = 198, .h = 148 }, 23, 23, 23);
    try testing.expectEqual(HostFrame{ .width = 400, .height = 300, .top = 23, .dx = -202, .dy = -175 }, low);
}

test "band_place: the band through the title bar above a floating host window" {
    const band: Rect = .{ .x = 298, .y = 50, .w = 4, .h = 300 };
    // A tiled host window: the band as it is, from the client at (100, 73).
    try testing.expectEqual(Rect{ .x = 198, .y = -23, .w = 4, .h = 300 }, band_place(band, .horizontal, 50, 0, 100, 73));
    // A floating one: 23 px more, up through the title bar.
    try testing.expectEqual(Rect{ .x = 198, .y = -23, .w = 4, .h = 323 }, band_place(band, .horizontal, 50, 23, 100, 50));
    // A band below the top row, or of a vertical split: not through.
    try testing.expectEqual(Rect{ .x = 198, .y = 150, .w = 4, .h = 100 }, band_place(.{ .x = 298, .y = 200, .w = 4, .h = 100 }, .horizontal, 50, 23, 100, 50));
    try testing.expectEqual(Rect{ .x = 0, .y = 100, .w = 400, .h = 4 }, band_place(.{ .x = 100, .y = 150, .w = 400, .h = 4 }, .vertical, 50, 23, 100, 50));
}
