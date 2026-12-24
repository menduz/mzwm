//! The panes of a host window: a proposal of the playground (not a feature
//! of kwm; FEATURES.md does not have it), after the split tree of Ghostty
//! (src/datastruct/split_tree.zig there). A host window holds a tree of
//! panes (scene.Node): a node is a pane (its tabs, the active one) or a
//! split of two nodes (`layout` horizontal or vertical, `ratio` the share of
//! the first one). A split at a pane puts the new pane on one side of its
//! place; the removal of a pane gives its place to its sibling. Each pane
//! shows the client of its active tab. `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

const scene = @import("scene.zig");
const Node = scene.Node;
const Pane = scene.Pane;


// Logical pixels.

/// The band between the two sides of a split.
pub const split_width = 4;
/// The share of a pane that a dropped tab takes.
pub const ratio = 0.5;
/// A drop this far (percent of the width or the height of the pane) from
/// an edge splits the pane at that edge; nearer the center, the tab joins
/// the tabs of the pane. 50: every drop splits (Ghostty).
pub const zone = 30;
/// The least size of a side of a split.
pub const min_size = 40;


pub const Rect = struct { x: i32, y: i32, w: i32, h: i32 };

pub const Direction = enum { left, right, up, down, center };


/// The place of a pane in a window.
pub const Slot = struct {
    pane: *Pane,
    rect: Rect,
};

/// The band between the two sides of a split, and the place of the whole
/// split (`box`).
pub const Band = struct {
    split: *Node,
    layout: scene.Layout,
    rect: Rect,
    box: Rect,
};


/// The places of the panes of `node` in `r`, with a band of `gap` between
/// the two sides of a split. The left or upper side gets round(ratio x (size
/// - gap)).
pub fn slots(node: *Node, r: Rect, gap: i32, panes: *std.ArrayListUnmanaged(Slot), bands: *std.ArrayListUnmanaged(Band), gpa: std.mem.Allocator) !void {
    switch (node.*) {
        .pane => |*p| try panes.append(gpa, .{ .pane = p, .rect = r }),
        .split => |s| {
            if (s.layout == .horizontal) {
                const lw = @max(0, round(@as(f64, @floatFromInt(r.w - gap)) * s.ratio));
                try slots(s.left, .{ .x = r.x, .y = r.y, .w = lw, .h = r.h }, gap, panes, bands, gpa);
                try bands.append(gpa, .{ .split = node, .layout = s.layout, .rect = .{ .x = r.x + lw, .y = r.y, .w = gap, .h = r.h }, .box = r });
                try slots(s.right, .{ .x = r.x + lw + gap, .y = r.y, .w = @max(0, r.w - lw - gap), .h = r.h }, gap, panes, bands, gpa);
            } else {
                const lh = @max(0, round(@as(f64, @floatFromInt(r.h - gap)) * s.ratio));
                try slots(s.left, .{ .x = r.x, .y = r.y, .w = r.w, .h = lh }, gap, panes, bands, gpa);
                try bands.append(gpa, .{ .split = node, .layout = s.layout, .rect = .{ .x = r.x, .y = r.y + lh, .w = r.w, .h = gap }, .box = r });
                try slots(s.right, .{ .x = r.x, .y = r.y + lh + gap, .w = r.w, .h = @max(0, r.h - lh - gap) }, gap, panes, bands, gpa);
            }
        },
    }
}


fn round(v: f64) i32 {
    return @intFromFloat(@round(v));
}


/// Divide the pane at `node` (a pane): a new pane with `tabs` takes the side
/// `direction` of its place, `share` of it. `node` becomes the split; the
/// pane of before moves to a new node. Returns the new pane.
pub fn split(sc: *scene.Scene, node: *Node, direction: Direction, share: f64, tabs: []const scene.Tab) !*Pane {
    std.debug.assert(node.* == .pane);
    const old = try sc.new_node(node.*);
    const added = try sc.new_pane(tabs, 0);
    const first = direction == .left or direction == .up;
    node.* = .{ .split = .{
        .id = sc.new_id(),
        .layout = if (direction == .left or direction == .right) .horizontal else .vertical,
        .ratio = if (first) share else 1 - share,
        .left = if (first) added else old,
        .right = if (first) old else added,
    } };
    return &added.pane;
}


/// Remove the pane `pane_id` from the tree at `root`: its sibling takes the
/// place of their split. False: it was the only pane (the tree is empty).
pub fn remove(root: *Node, pane_id: u32) bool {
    switch (root.*) {
        .pane => |p| return p.id != pane_id,
        .split => |s| {
            if (s.left.id() == pane_id and s.left.* == .pane) {
                root.* = s.right.*;
                return true;
            }
            if (s.right.id() == pane_id and s.right.* == .pane) {
                root.* = s.left.*;
                return true;
            }
            return remove(s.left, pane_id) and remove(s.right, pane_id);
        },
    }
}


/// Where a drop at (`x`, `y`) in a pane of `w` x `h` goes: the nearest edge
/// (calcDropDirection of the surface of Ghostty), or the center when the
/// point is `zone_percent` percent or more from every edge.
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
/// dropped tab, for the overlay.
pub fn drop_part(direction: Direction, w: i32, h: i32, share: f64) Rect {
    const pw = round(@as(f64, @floatFromInt(w)) * share);
    const ph = round(@as(f64, @floatFromInt(h)) * share);
    return switch (direction) {
        .left => .{ .x = 0, .y = 0, .w = pw, .h = h },
        .right => .{ .x = w - pw, .y = 0, .w = pw, .h = h },
        .up => .{ .x = 0, .y = 0, .w = w, .h = ph },
        .down, .center => .{ .x = 0, .y = h - ph, .w = w, .h = ph },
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
/// its width.
pub fn band_fills(layout: scene.Layout, w: i32, h: i32, u: i32) [3]Fill {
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
/// `gap`; each side keeps `min` pixels.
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

test "slots: the panes of a tree, with the bands between them" {
    var sc: scene.Scene = .init(testing.allocator);
    defer sc.deinit();
    const root = try sc.new_pane(&.{.{ .title = "a" }}, 0);
    _ = try split(&sc, root, .right, 0.5, &.{.{ .title = "b" }});
    try testing.expect(root.* == .split);
    try testing.expectEqual(scene.Layout.horizontal, root.split.layout);
    try testing.expectEqualStrings("a", root.split.left.pane.tabs.items[0].title);
    try testing.expectEqualStrings("b", root.split.right.pane.tabs.items[0].title);
    // The right pane above and below.
    _ = try split(&sc, root.split.right, .down, 0.25, &.{.{ .title = "c" }});
    try testing.expectEqual(@as(f64, 0.75), root.split.right.split.ratio);
    try testing.expectEqualStrings("c", root.split.right.split.right.pane.tabs.items[0].title);

    var panes: std.ArrayListUnmanaged(Slot) = .empty;
    defer panes.deinit(testing.allocator);
    var bands: std.ArrayListUnmanaged(Band) = .empty;
    defer bands.deinit(testing.allocator);
    try slots(root, .{ .x = 0, .y = 0, .w = 104, .h = 84 }, 4, &panes, &bands, testing.allocator);
    try testing.expectEqual(@as(usize, 3), panes.items.len);
    try testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 50, .h = 84 }, panes.items[0].rect);
    try testing.expectEqual(Rect{ .x = 54, .y = 0, .w = 50, .h = 60 }, panes.items[1].rect);
    try testing.expectEqual(Rect{ .x = 54, .y = 64, .w = 50, .h = 20 }, panes.items[2].rect);
    try testing.expectEqual(@as(usize, 2), bands.items.len);
    try testing.expectEqual(Rect{ .x = 50, .y = 0, .w = 4, .h = 84 }, bands.items[0].rect);
    try testing.expectEqual(Rect{ .x = 54, .y = 60, .w = 50, .h = 4 }, bands.items[1].rect);

    // The removal of "b" gives its place to "c"; the removal of "c" leaves "a".
    const b_id = root.split.right.split.left.id();
    try testing.expect(remove(root, b_id));
    try testing.expectEqualStrings("c", root.split.right.pane.tabs.items[0].title);
    try testing.expect(remove(root, root.split.right.id()));
    try testing.expect(root.* == .pane);
    try testing.expectEqualStrings("a", root.pane.tabs.items[0].title);
    try testing.expect(!remove(root, root.id()));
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
}

test "drop_part, band_fills and ratio_at" {
    try testing.expectEqual(Rect{ .x = 60, .y = 0, .w = 40, .h = 50 }, drop_part(.right, 100, 50, 0.4));
    try testing.expectEqual(Rect{ .x = 0, .y = 0, .w = 100, .h = 25 }, drop_part(.up, 100, 50, 0.5));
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
}
