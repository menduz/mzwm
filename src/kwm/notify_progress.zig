//! The progress bar of a notification, without Wayland objects.
//! notify_view.zig draws it. Refer to doc/dunst.md, section 7.
//!
//! - The progress bar is the progress bar of win-classic-theme
//!   (gtk-progressbar.css), as a text box (gtk-entry.css): a sunken edge of
//!   two lines and the window color inside. The outer edge has the shadow
//!   at the top and the left, the highlight at the bottom and the right; the
//!   inner edge has the frame at the top and the left, the face at the
//!   bottom and the right.
//! - The part of the progress fills the inside from the left, in the
//!   selection color. A progress above 100 fills all the inside.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
    }
};

pub const Color = enum { highlight, face, shadow, frame, window, progress };

pub const Fill = struct { color: Color, rect: Rect };

/// The progress bar of `w` x `h` pixels at 0, 0 with the progress
/// `progress` (0 to 100), with lines of `unit` pixels (the scale of the
/// output): rectangles to fill in this order.
pub fn fills(progress: i32, w: i32, h: i32, unit: i32) [6]Fill {
    const u = @max(1, unit);
    const inside_w = @max(0, w - 4 * u);
    const done = @divFloor(inside_w * std.math.clamp(progress, 0, 100), 100);
    return .{
        .{ .color = .highlight, .rect = .{ .x = 0, .y = 0, .width = w, .height = h } },
        .{ .color = .shadow, .rect = .{ .x = 0, .y = 0, .width = w - u, .height = h - u } },
        .{ .color = .face, .rect = .{ .x = u, .y = u, .width = w - 2 * u, .height = h - 2 * u } },
        .{ .color = .frame, .rect = .{ .x = u, .y = u, .width = w - 3 * u, .height = h - 3 * u } },
        .{ .color = .window, .rect = .{ .x = 2 * u, .y = 2 * u, .width = inside_w, .height = h - 4 * u } },
        .{ .color = .progress, .rect = .{ .x = 2 * u, .y = 2 * u, .width = done, .height = h - 4 * u } },
    };
}

/// The color at `x`, `y` after the fills of `fills`.
fn color_at(list: [6]Fill, x: i32, y: i32) ?Color {
    var result: ?Color = null;
    for (list) |f| {
        if (f.rect.contains(x, y)) result = f.color;
    }
    return result;
}

test "fills: a sunken edge of two lines, as a text box" {
    const f = fills(50, 100, 18, 1);
    // The outer edge.
    try testing.expectEqual(Color.shadow, color_at(f, 0, 0).?);
    try testing.expectEqual(Color.shadow, color_at(f, 50, 0).?);
    try testing.expectEqual(Color.shadow, color_at(f, 0, 9).?);
    try testing.expectEqual(Color.highlight, color_at(f, 99, 9).?);
    try testing.expectEqual(Color.highlight, color_at(f, 50, 17).?);
    try testing.expectEqual(Color.highlight, color_at(f, 99, 17).?);
    // The inner edge.
    try testing.expectEqual(Color.frame, color_at(f, 1, 1).?);
    try testing.expectEqual(Color.frame, color_at(f, 50, 1).?);
    try testing.expectEqual(Color.frame, color_at(f, 1, 9).?);
    try testing.expectEqual(Color.face, color_at(f, 98, 9).?);
    try testing.expectEqual(Color.face, color_at(f, 50, 16).?);
    try testing.expectEqual(Color.face, color_at(f, 98, 16).?);
    try testing.expect(color_at(f, 100, 9) == null);
    try testing.expect(color_at(f, 50, 18) == null);
}

test "fills: the progress fills the inside from the left, the window color after it" {
    const f = fills(50, 104, 18, 1);
    // The inside is 100 pixels wide, from x 2.
    try testing.expectEqual(Color.progress, color_at(f, 2, 2).?);
    try testing.expectEqual(Color.progress, color_at(f, 51, 15).?);
    try testing.expectEqual(Color.window, color_at(f, 52, 2).?);
    try testing.expectEqual(Color.window, color_at(f, 101, 15).?);
    try testing.expectEqual(Color.face, color_at(f, 102, 15).?);
}

test "fills: no progress, and a progress above 100" {
    const empty = fills(0, 104, 18, 1);
    try testing.expectEqual(Color.window, color_at(empty, 2, 2).?);
    const full = fills(250, 104, 18, 1);
    try testing.expectEqual(Color.progress, color_at(full, 101, 15).?);
    try testing.expectEqual(Color.face, color_at(full, 102, 15).?);
}

test "fills: the lines of the edge are as wide as the scale" {
    const f = fills(100, 208, 36, 2);
    try testing.expectEqual(Color.shadow, color_at(f, 1, 1).?);
    try testing.expectEqual(Color.frame, color_at(f, 3, 3).?);
    try testing.expectEqual(Color.progress, color_at(f, 4, 4).?);
    try testing.expectEqual(Color.progress, color_at(f, 203, 31).?);
    try testing.expectEqual(Color.face, color_at(f, 204, 32).?);
    try testing.expectEqual(Color.highlight, color_at(f, 206, 34).?);
}
