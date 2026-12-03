//! The buttons of the actions of a notification, as the push buttons of a
//! dialog of win-classic-theme, without Wayland objects. notify_view.zig
//! draws them. Refer to doc/dunst.md, section 11.
//!
//! - Each action has a button, but the action "default": the notification
//!   specification makes it the action of a click on the notification. A
//!   notification without other actions has no buttons.
//! - The buttons are in the bottom right corner, in the order of the
//!   actions, as the buttons of a dialog. A button is as wide as its label
//!   with a margin, at least `notify_constants.button_min_width`. Buttons
//!   that do not fit in one row go to more rows; the last row is at the
//!   bottom, each row at the right.
//! - The bevel of a push button: the outer edge has the highlight at the top
//!   and the left, the frame at the bottom and the right; the inner edge has
//!   the face and the shadow. A pressed button has the inverted bevel, and
//!   its label moves one line to the bottom right.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;

/// An action gets a button.
pub fn has_button(key: []const u8) bool {
    return !mem.eql(u8, key, "default");
}

pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
    }
};

/// The place of each button of `widths` in a box with the right edge
/// `right` and the bottom edge `bottom`, at most `max_width` wide. The
/// buttons have the height `height` and `gap` between them. Writes the
/// rectangles to `out` (the length of `widths`) and returns the height of
/// all rows.
pub fn layout(widths: []const i32, right: i32, bottom: i32, max_width: i32, height: i32, gap: i32, out: []Rect) i32 {
    std.debug.assert(out.len >= widths.len);
    if (widths.len == 0) return 0;

    // The rows, from the first button: as many buttons as fit.
    var row_starts: [64]usize = undefined;
    var rows: usize = 0;
    var row_width: i32 = 0;
    for (widths, 0..) |w, i| {
        const needed = if (row_width == 0) w else row_width + gap + w;
        if (row_width == 0 or needed > max_width) {
            if (rows == row_starts.len) break;
            row_starts[rows] = i;
            rows += 1;
            row_width = w;
        } else row_width = needed;
    }

    const total = @as(i32, @intCast(rows)) * height + @as(i32, @intCast(rows - 1)) * gap;
    var r: usize = 0;
    while (r < rows) : (r += 1) {
        const start = row_starts[r];
        const end = if (r + 1 < rows) row_starts[r + 1] else widths.len;
        // The width of the row, then from the left of the row.
        var w_row: i32 = 0;
        for (widths[start..end], 0..) |w, k| w_row += w + @as(i32, if (k > 0) gap else 0);
        var x = right - w_row;
        const y = bottom - total + @as(i32, @intCast(r)) * (height + gap);
        for (widths[start..end], start..) |w, i| {
            out[i] = .{ .x = x, .y = y, .width = w, .height = height };
            x += w + gap;
        }
    }
    return total;
}

/// The width of a button with a label of `label_width`.
pub fn width(label_width: i32, padding: i32, min_width: i32) i32 {
    return @max(min_width, label_width + 2 * padding);
}

pub const Color = enum { highlight, face, shadow, frame };

pub const Fill = struct { color: Color, rect: Rect };

/// The bevel of a button of `w` x `h` pixels at 0, 0, with lines of `unit`
/// pixels (the scale of the output): rectangles to fill in this order.
pub fn bevel(pressed: bool, w: i32, h: i32, unit: i32) [5]Fill {
    const u = @max(1, unit);
    if (!pressed) return .{
        .{ .color = .frame, .rect = .{ .x = 0, .y = 0, .width = w, .height = h } },
        .{ .color = .highlight, .rect = .{ .x = 0, .y = 0, .width = w - u, .height = h - u } },
        .{ .color = .shadow, .rect = .{ .x = u, .y = u, .width = w - 2 * u, .height = h - 2 * u } },
        .{ .color = .face, .rect = .{ .x = u, .y = u, .width = w - 3 * u, .height = h - 3 * u } },
        .{ .color = .face, .rect = .{ .x = 0, .y = 0, .width = 0, .height = 0 } },
    };
    return .{
        .{ .color = .highlight, .rect = .{ .x = 0, .y = 0, .width = w, .height = h } },
        .{ .color = .frame, .rect = .{ .x = 0, .y = 0, .width = w, .height = u } },
        .{ .color = .frame, .rect = .{ .x = 0, .y = 0, .width = u, .height = h } },
        .{ .color = .shadow, .rect = .{ .x = u, .y = u, .width = w - 2 * u, .height = h - 2 * u } },
        .{ .color = .face, .rect = .{ .x = 2 * u, .y = 2 * u, .width = w - 3 * u, .height = h - 3 * u } },
    };
}

/// The color at `x`, `y` after the fills of `bevel`.
fn color_at(fills: [5]Fill, x: i32, y: i32) ?Color {
    var result: ?Color = null;
    for (fills) |f| {
        if (f.rect.contains(x, y)) result = f.color;
    }
    return result;
}

test "has_button: not the default action" {
    try testing.expect(!has_button("default"));
    try testing.expect(has_button("open"));
}

test "layout: one row in the bottom right corner, in the order of the actions" {
    var out: [2]Rect = undefined;
    const h = layout(&.{ 75, 90 }, 400, 300, 380, 23, 6, &out);
    try testing.expectEqual(@as(i32, 23), h);
    try testing.expectEqual(Rect{ .x = 400 - 90 - 6 - 75, .y = 277, .width = 75, .height = 23 }, out[0]);
    try testing.expectEqual(Rect{ .x = 310, .y = 277, .width = 90, .height = 23 }, out[1]);
    try testing.expect(out[1].contains(399, 299));
    try testing.expect(!out[1].contains(400, 299));
    try testing.expect(!out[1].contains(399, 300));
}

test "layout: buttons that do not fit go to a new row; the last row is at the bottom" {
    var out: [3]Rect = undefined;
    const h = layout(&.{ 100, 100, 100 }, 400, 300, 210, 23, 6, &out);
    try testing.expectEqual(@as(i32, 2 * 23 + 6), h);
    // The first two buttons in the upper row, the third one alone below.
    try testing.expectEqual(@as(i32, 248), out[0].y);
    try testing.expectEqual(out[0].y, out[1].y);
    try testing.expectEqual(@as(i32, 400 - 206), out[0].x);
    try testing.expectEqual(Rect{ .x = 300, .y = 277, .width = 100, .height = 23 }, out[2]);
}

test "layout: a button wider than the box has its own row" {
    var out: [2]Rect = undefined;
    _ = layout(&.{ 500, 75 }, 400, 300, 380, 23, 6, &out);
    try testing.expectEqual(@as(i32, -100), out[0].x);
    try testing.expectEqual(@as(i32, 325), out[1].x);
    try testing.expect(out[0].y < out[1].y);
}

test "width: the label with its margins, at least the minimum" {
    try testing.expectEqual(@as(i32, 75), width(20, 8, 75));
    try testing.expectEqual(@as(i32, 116), width(100, 8, 75));
}

test "bevel: the edges of a push button" {
    // Raised: highlight at the top left, frame at the bottom right, shadow
    // inside it.
    const up = bevel(false, 75, 23, 1);
    try testing.expectEqual(Color.highlight, color_at(up, 0, 0));
    try testing.expectEqual(Color.highlight, color_at(up, 73, 0));
    try testing.expectEqual(Color.frame, color_at(up, 74, 0));
    try testing.expectEqual(Color.frame, color_at(up, 0, 22));
    try testing.expectEqual(Color.shadow, color_at(up, 73, 5));
    try testing.expectEqual(Color.shadow, color_at(up, 5, 21));
    try testing.expectEqual(Color.face, color_at(up, 1, 1));
    try testing.expectEqual(Color.face, color_at(up, 72, 20));
    try testing.expectEqual(@as(?Color, null), color_at(up, 75, 5));
    // Pressed: inverted.
    const down = bevel(true, 75, 23, 1);
    try testing.expectEqual(Color.frame, color_at(down, 0, 0));
    try testing.expectEqual(Color.frame, color_at(down, 74, 0));
    try testing.expectEqual(Color.shadow, color_at(down, 1, 1));
    try testing.expectEqual(Color.highlight, color_at(down, 74, 22));
    try testing.expectEqual(Color.highlight, color_at(down, 74, 1));
    try testing.expectEqual(Color.face, color_at(down, 2, 2));
    try testing.expectEqual(Color.face, color_at(down, 73, 21));
    // At scale 2 each line has two pixels.
    const big = bevel(false, 150, 46, 2);
    try testing.expectEqual(Color.highlight, color_at(big, 1, 1));
    try testing.expectEqual(Color.face, color_at(big, 2, 2));
    try testing.expectEqual(Color.shadow, color_at(big, 147, 10));
    try testing.expectEqual(Color.frame, color_at(big, 148, 10));
}
