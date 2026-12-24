//! A press on the border of a window resizes the window, without Wayland
//! objects. seat.zig and window.zig give the values of the window and of the
//! layout to these functions. `zig build test` runs the tests below.
//!
//! - A floating window: the edge or the corner under the pointer follows the
//!   pointer, in the two directions.
//! - A tiled window: only the edge that faces the next column follows the
//!   pointer. The column of the window and the next column change their
//!   widths together: the `mfact` of the layout changes. The height of a
//!   window in a column does not change. With the master area at the top or
//!   at the bottom, the columns are rows, and only the height changes.
//! - The layouts with a master area and columns: tile, deck and
//!   centered_master. The other layouts do not resize from the border.
//!
//! A client with client side decorations asks for a resize from its frame
//! (xdg_toplevel.resize). kwm uses the same rules for it.
//!
//! The limits of a resize by the user (the border, the pointer_resize
//! binding, the resize binding):
//!
//! - A window does not become smaller than `resize.min_width` x
//!   `resize.min_height` of the configuration. A window that is smaller at
//!   the start (the client selected that size) keeps its size: the resize
//!   does not make it larger at once, and does not make it smaller.
//! - A column of a tiled window keeps the minimum width, plus the border.
//!   An `mfact` out of that limit at the start (from the keys) stays.
//! - The size hints of the client (xdg_toplevel.set_min_size and
//!   set_max_size) are limits of a floating window. When the minimum and the
//!   maximum of a direction are the same, the client does not let the size
//!   change in that direction: the resize does not move these edges.

const std = @import("std");
const testing = std.testing;

const types = @import("../types.zig");

pub const Direction = types.Direction;
pub const MasterLocation = types.LayoutMasterLocation;


/// The edges that a resize moves. `forward`: the right or the bottom edge.
/// `reverse`: the left or the top edge. null: the size does not change in
/// this direction.
pub const Edges = struct {
    horizontal: ?Direction,
    vertical: ?Direction,
};


/// The length of a corner along each edge, in logical pixels. A press on the
/// border at this distance or less from a corner moves the two edges of the
/// corner.
pub const corner = 16;


/// The edges under the pointer (`x`, `y`) in a border of `width` x `height`,
/// with lines of `border` pixels. The coordinates are relative to the top
/// left corner of the border. null: the pointer is not on the border.
pub fn edges(x: i32, y: i32, width: i32, height: i32, border: i32) ?Edges {
    if (border <= 0) return null;
    if (x < 0 or y < 0 or x >= width or y >= height) return null;

    var result: Edges = .{
        .horizontal = if (x < border) .reverse else if (x >= width - border) .forward else null,
        .vertical = if (y < border) .reverse else if (y >= height - border) .forward else null,
    };
    if (result.horizontal == null and result.vertical == null) return null;

    // Near a corner, the other edge of the corner also moves.
    if (result.vertical == null) {
        result.vertical = if (y < corner) .reverse else if (y >= height - corner) .forward else null;
    } else if (result.horizontal == null) {
        result.horizontal = if (x < corner) .reverse else if (x >= width - corner) .forward else null;
    }
    return result;
}


/// The size hints of a client, in logical pixels. 0: no limit.
pub const SizeHint = struct {
    min_width: i32 = 0,
    max_width: i32 = 0,
    min_height: i32 = 0,
    max_height: i32 = 0,

    pub fn fixed_width(hint: SizeHint) bool {
        return hint.max_width > 0 and hint.min_width == hint.max_width;
    }

    pub fn fixed_height(hint: SizeHint) bool {
        return hint.max_height > 0 and hint.min_height == hint.max_height;
    }
};


/// The edges of `e` that the client lets move. null: no edge.
pub fn resizable(e: Edges, hint: SizeHint) ?Edges {
    const result: Edges = .{
        .horizontal = if (hint.fixed_width()) null else e.horizontal,
        .vertical = if (hint.fixed_height()) null else e.vertical,
    };
    if (result.horizontal == null and result.vertical == null) return null;
    return result;
}


/// The size in one direction after a resize of `delta` pixels from `start`.
/// `min`: the minimum of the configuration. `client_min`, `client_max`: the
/// size hints of the client, 0 for no limit.
pub fn size(start: i32, delta: i32, min: i32, client_min: i32, client_max: i32) i32 {
    // A window smaller than the minimum keeps its size.
    const lower = @max(@min(min, start), client_min, 1);
    const result = @max(start + delta, lower);
    if (client_max <= 0) return result;
    return @min(result, @max(client_max, lower));
}


pub const Axis = enum { horizontal, vertical };


/// A resize of a tiled window from its border: the change of `mfact`.
pub const Plan = struct {
    axis: Axis,
    /// The edge of the window that follows the pointer.
    edge: Direction,
    /// The change of `mfact` for each logical pixel of motion along `axis`.
    per_pixel: f32,
    /// The limits of `mfact`: each column keeps its minimum size.
    lower: f32,
    upper: f32,

    /// The `mfact` after a motion of (`dx`, `dy`) from the press. `start`:
    /// the `mfact` at the press. A `start` out of the limits stays.
    pub fn mfact(plan: Plan, start: f32, dx: i32, dy: i32) f32 {
        const d: f32 = @floatFromInt(switch (plan.axis) {
            .horizontal => dx,
            .vertical => dy,
        });
        return std.math.clamp(start + plan.per_pixel * d, @min(plan.lower, start), @max(plan.upper, start));
    }

    /// The edges that the resize moves, for the cursor.
    pub fn direction(plan: Plan) Edges {
        return switch (plan.axis) {
            .horizontal => .{ .horizontal = plan.edge, .vertical = null },
            .vertical => .{ .horizontal = null, .vertical = plan.edge },
        };
    }
};


fn on_axis(axis: Axis, e: Edges) ?Direction {
    return switch (axis) {
        .horizontal => e.horizontal,
        .vertical => e.vertical,
    };
}


/// `span`: the pixels for an `mfact` of 1. `lower`, `upper`: the limits of
/// `mfact`. When the space is too small for the limits, `mfact` stays near
/// 0.5.
fn plan_for(axis: Axis, edge: Direction, grows_master: Direction, span: i32, lower: f32, upper: f32) ?Plan {
    if (span <= 0) return null;
    const sign: f32 = switch (grows_master) {
        .forward => 1,
        .reverse => -1,
    };
    const fits = lower <= upper;
    return .{
        .axis = axis,
        .edge = edge,
        .per_pixel = sign / @as(f32, @floatFromInt(span)),
        .lower = if (fits) @max(0, lower) else 0.5,
        .upper = if (fits) @min(1, upper) else 0.5,
    };
}


fn ratio(a: i32, b: i32) f32 {
    return @as(f32, @floatFromInt(a)) / @as(f32, @floatFromInt(b));
}


/// The tile and deck layouts: the master column and the stack column.
/// `master`: the window is in the master column. `has_stack`: the layout has
/// a stack column. `span`: the logical pixels of the two columns together,
/// without the gap between them. The master column has `mfact` x `span`.
/// `min_column`: the minimum of each column, in pixels of `span`. null: the
/// edges do not face the other column.
pub fn tile(location: MasterLocation, master: bool, has_stack: bool, e: Edges, span: i32, min_column: i32) ?Plan {
    if (!has_stack) return null;
    const axis: Axis = switch (location) {
        .left, .right => .horizontal,
        .top, .bottom => .vertical,
    };
    const edge = on_axis(axis, e) orelse return null;
    // The edge of the master column that faces the stack.
    const master_edge: Direction = switch (location) {
        .left, .top => .forward,
        .right, .bottom => .reverse,
    };
    // The stack has its edge on the other side of the gap.
    if ((edge == master_edge) != master) return null;
    // The edge between the columns goes away from the master area: the
    // master column becomes wider.
    if (span <= 0) return null;
    const limit = ratio(min_column, span);
    return plan_for(axis, edge, master_edge, span, limit, 1 - limit);
}


pub const CenteredColumn = enum { left, master, right };

/// The stack windows of the centered_master layout at each side of the
/// master column. Refer to layout/centered_master.zig.
pub fn centered_stacks(nstack: i32) struct { left: i32, right: i32 } {
    const left: i32 = if (nstack <= 0) 0 else if (nstack == 1) 1 else @divFloor(nstack, 2);
    return .{ .left = left, .right = @max(0, nstack - left) };
}

/// The column of the window at `index` in the centered_master layout. The
/// master windows come first, then the right stack, then the left stack.
pub fn centered_column(index: i32, nmaster: i32, n_right: i32) CenteredColumn {
    if (index < nmaster) return .master;
    if (index < nmaster + n_right) return .right;
    return .left;
}


/// The centered_master layout: a stack column at each side of the master
/// column. The master column stays at the center, thus a motion of 1 pixel of
/// an edge changes the master column by 2 pixels. `usable`: the logical
/// pixels of the three columns. The master column has `mfact` x `usable`,
/// and each stack column half of the rest. `min_column`: the minimum of each
/// column, in pixels of `usable`. null: the edges do not face an other
/// column.
pub fn centered(axis: Axis, column: CenteredColumn, n_left: i32, n_right: i32, e: Edges, usable: i32, min_column: i32) ?Plan {
    const edge = on_axis(axis, e) orelse return null;
    const grows_master: Direction = switch (column) {
        .master => blk: {
            if (edge == .forward and n_right <= 0) return null;
            if (edge == .reverse and n_left <= 0) return null;
            break :blk edge;
        },
        .right => if (edge == .reverse) .forward else return null,
        .left => if (edge == .forward) .reverse else return null,
    };
    if (usable <= 0) return null;
    const limit = ratio(min_column, usable);
    return plan_for(axis, edge, grows_master, @divFloor(usable, 2), limit, 1 - 2 * limit);
}


test "edges: the sides and the corners of a border" {
    // A border of 3 pixels around 100 x 200.
    const w = 106;
    const h = 206;
    try testing.expectEqual(@as(?Edges, .{ .horizontal = .reverse, .vertical = null }), edges(1, 100, w, h, 3));
    try testing.expectEqual(@as(?Edges, .{ .horizontal = .forward, .vertical = null }), edges(w - 1, 100, w, h, 3));
    try testing.expectEqual(@as(?Edges, .{ .horizontal = null, .vertical = .reverse }), edges(50, 0, w, h, 3));
    try testing.expectEqual(@as(?Edges, .{ .horizontal = null, .vertical = .forward }), edges(50, h - 3, w, h, 3));

    // The corners, also along the edges.
    try testing.expectEqual(@as(?Edges, .{ .horizontal = .reverse, .vertical = .reverse }), edges(0, 0, w, h, 3));
    try testing.expectEqual(@as(?Edges, .{ .horizontal = .reverse, .vertical = .reverse }), edges(1, corner - 1, w, h, 3));
    try testing.expectEqual(@as(?Edges, .{ .horizontal = .reverse, .vertical = null }), edges(1, corner, w, h, 3));
    try testing.expectEqual(@as(?Edges, .{ .horizontal = .forward, .vertical = .forward }), edges(w - corner, h - 1, w, h, 3));
    try testing.expectEqual(@as(?Edges, .{ .horizontal = null, .vertical = .forward }), edges(w - corner - 1, h - 1, w, h, 3));

    // Not on the border.
    try testing.expectEqual(@as(?Edges, null), edges(50, 100, w, h, 3));
    try testing.expectEqual(@as(?Edges, null), edges(-1, 100, w, h, 3));
    try testing.expectEqual(@as(?Edges, null), edges(w, 100, w, h, 3));
    try testing.expectEqual(@as(?Edges, null), edges(0, 0, w, h, 0));
}


test "tile: only the edge between the columns" {
    const right: Edges = .{ .horizontal = .forward, .vertical = null };
    const left: Edges = .{ .horizontal = .reverse, .vertical = null };
    const bottom: Edges = .{ .horizontal = null, .vertical = .forward };

    // The master area at the left: the right edge of the master window and
    // the left edge of a stack window.
    try testing.expect(tile(.left, true, true, right, 1000, 50) != null);
    try testing.expect(tile(.left, false, true, left, 1000, 50) != null);
    try testing.expectEqual(@as(?Plan, null), tile(.left, true, true, left, 1000, 50));
    try testing.expectEqual(@as(?Plan, null), tile(.left, false, true, right, 1000, 50));

    // No vertical resize, also from a corner.
    try testing.expectEqual(@as(?Plan, null), tile(.left, true, true, bottom, 1000, 50));
    const from_corner = tile(.left, true, true, .{ .horizontal = .forward, .vertical = .forward }, 1000, 50).?;
    try testing.expectEqual(Edges{ .horizontal = .forward, .vertical = null }, from_corner.direction());

    // One column: nothing to resize.
    try testing.expectEqual(@as(?Plan, null), tile(.left, true, false, right, 1000, 50));

    // The master area at the right: the left edge of the master window.
    try testing.expect(tile(.right, true, true, left, 1000, 50) != null);
    try testing.expectEqual(@as(?Plan, null), tile(.right, true, true, right, 1000, 50));

    // The master area at the top: the columns are rows.
    try testing.expect(tile(.top, true, true, bottom, 1000, 50) != null);
    try testing.expectEqual(@as(?Plan, null), tile(.top, true, true, right, 1000, 50));
}


test "tile: the edge follows the pointer" {
    const right: Edges = .{ .horizontal = .forward, .vertical = null };
    const left: Edges = .{ .horizontal = .reverse, .vertical = null };

    // 1000 pixels for the two columns: 100 pixels is 0.1 of mfact.
    const master = tile(.left, true, true, right, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), master.mfact(0.6, 100, 37), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.5), master.mfact(0.6, -100, 0), 0.0001);

    // The stack window moves the same edge: to the right, the master column
    // becomes wider.
    const stack = tile(.left, false, true, left, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), stack.mfact(0.6, 100, 0), 0.0001);

    // The master area at the right: to the left, the master column becomes
    // wider.
    const mirrored = tile(.right, true, true, left, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), mirrored.mfact(0.6, -100, 0), 0.0001);
    const mirrored_stack = tile(.right, false, true, right, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), mirrored_stack.mfact(0.6, -100, 0), 0.0001);

    // The rows of the master area at the bottom use the vertical motion.
    const rows = tile(.bottom, true, true, .{ .horizontal = null, .vertical = .reverse }, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), rows.mfact(0.6, 500, -100), 0.0001);

    // Each column keeps its minimum: 50 of 1000 pixels.
    try testing.expectApproxEqAbs(@as(f32, 0.95), master.mfact(0.6, 5000, 0), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.05), master.mfact(0.6, -5000, 0), 0.0001);

    // An mfact out of the limits at the start stays: the drag does not move
    // the edge at once.
    try testing.expectApproxEqAbs(@as(f32, 0.98), master.mfact(0.98, 0, 0), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.98), master.mfact(0.98, 100, 0), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.88), master.mfact(0.98, -100, 0), 0.0001);

    // The space is too small for two columns of the minimum: mfact stays.
    const small = tile(.left, true, true, right, 1000, 600).?;
    try testing.expectApproxEqAbs(@as(f32, 0.6), small.mfact(0.6, 100, 0), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.5), small.mfact(0.6, -300, 0), 0.0001);
}


test "centered: the stacks at the two sides" {
    try testing.expectEqual(@as(i32, 0), centered_stacks(0).left);
    try testing.expectEqual(@as(i32, 0), centered_stacks(0).right);
    try testing.expectEqual(@as(i32, 1), centered_stacks(1).left);
    try testing.expectEqual(@as(i32, 0), centered_stacks(1).right);
    try testing.expectEqual(@as(i32, 1), centered_stacks(3).left);
    try testing.expectEqual(@as(i32, 2), centered_stacks(3).right);

    try testing.expectEqual(CenteredColumn.master, centered_column(0, 1, 2));
    try testing.expectEqual(CenteredColumn.right, centered_column(2, 1, 2));
    try testing.expectEqual(CenteredColumn.left, centered_column(3, 1, 2));
}


test "centered: the master column stays at the center" {
    const right: Edges = .{ .horizontal = .forward, .vertical = null };
    const left: Edges = .{ .horizontal = .reverse, .vertical = null };

    // 1000 pixels: an edge that moves 100 pixels changes the master column by
    // 200 pixels, 0.2 of mfact.
    const master_right = centered(.horizontal, .master, 1, 1, right, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), master_right.mfact(0.5, 100, 0), 0.0001);
    const master_left = centered(.horizontal, .master, 1, 1, left, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), master_left.mfact(0.5, -100, 0), 0.0001);
    // A stack window moves the same edge as the master window.
    const right_stack = centered(.horizontal, .right, 1, 1, left, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), right_stack.mfact(0.5, 100, 0), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.3), right_stack.mfact(0.5, -100, 0), 0.0001);
    const left_stack = centered(.horizontal, .left, 1, 1, right, 1000, 50).?;
    try testing.expectApproxEqAbs(@as(f32, 0.7), left_stack.mfact(0.5, -100, 0), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.3), left_stack.mfact(0.5, 100, 0), 0.0001);

    // The outer edges do not face a column.
    try testing.expectEqual(@as(?Plan, null), centered(.horizontal, .right, 1, 1, right, 1000, 50));
    try testing.expectEqual(@as(?Plan, null), centered(.horizontal, .left, 1, 1, left, 1000, 50));

    // One stack window: it is at the left, and the right edge of the master
    // column is at the edge of the output.
    try testing.expectEqual(@as(?Plan, null), centered(.horizontal, .master, 1, 0, right, 1000, 50));
    try testing.expect(centered(.horizontal, .master, 1, 0, left, 1000, 50) != null);

    // No vertical resize.
    try testing.expectEqual(@as(?Plan, null), centered(.horizontal, .master, 1, 1, .{ .horizontal = null, .vertical = .forward }, 1000, 50));
}


test "centered: each column keeps its minimum" {
    const right: Edges = .{ .horizontal = .forward, .vertical = null };
    // 1000 pixels, columns of 100 pixels or more: the master column has
    // 0.1 or more, and each stack column (1 - mfact) / 2, thus 0.8 or less.
    const master = centered(.horizontal, .master, 1, 1, right, 1000, 100).?;
    try testing.expectApproxEqAbs(@as(f32, 0.8), master.mfact(0.5, 1000, 0), 0.0001);
    try testing.expectApproxEqAbs(@as(f32, 0.1), master.mfact(0.5, -1000, 0), 0.0001);
}


test "size: the minimum of the configuration and the hints of the client" {
    // A window of 500 pixels, a minimum of 200.
    try testing.expectEqual(@as(i32, 550), size(500, 50, 200, 0, 0));
    try testing.expectEqual(@as(i32, 200), size(500, -400, 200, 0, 0));

    // A window smaller than the minimum keeps its size, and can become
    // larger.
    try testing.expectEqual(@as(i32, 150), size(150, 0, 200, 0, 0));
    try testing.expectEqual(@as(i32, 150), size(150, -100, 200, 0, 0));
    try testing.expectEqual(@as(i32, 180), size(150, 30, 200, 0, 0));
    try testing.expectEqual(@as(i32, 300), size(150, 150, 200, 0, 0));

    // The hints of the client.
    try testing.expectEqual(@as(i32, 300), size(500, -400, 200, 300, 0));
    try testing.expectEqual(@as(i32, 600), size(500, 400, 200, 0, 600));
    try testing.expectEqual(@as(i32, 1), size(10, -100, 0, 0, 0));
}


test "resizable: a fixed direction does not change" {
    const corner_edges: Edges = .{ .horizontal = .forward, .vertical = .forward };
    try testing.expectEqual(@as(?Edges, corner_edges), resizable(corner_edges, .{}));
    try testing.expectEqual(@as(?Edges, corner_edges), resizable(corner_edges, .{ .min_width = 100, .max_width = 200 }));

    const fixed_width: SizeHint = .{ .min_width = 300, .max_width = 300 };
    try testing.expectEqual(@as(?Edges, .{ .horizontal = null, .vertical = .forward }), resizable(corner_edges, fixed_width));
    try testing.expectEqual(@as(?Edges, null), resizable(.{ .horizontal = .forward, .vertical = null }, fixed_width));

    const fixed: SizeHint = .{ .min_width = 300, .max_width = 300, .min_height = 200, .max_height = 200 };
    try testing.expectEqual(@as(?Edges, null), resizable(corner_edges, fixed));
}
