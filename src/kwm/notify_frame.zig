//! The frame and the title bar of a notification, as a palette window of
//! Windows, without Wayland objects. notify_view.zig draws them. Refer to
//! doc/dunst.md, section 7.
//!
//! - The frame: an outline of 1 line in the border color of the
//!   notification, then the window border of Windows (raised_border.zig): a
//!   raised outer edge (face at the top and the left, frame at the bottom
//!   and the right), a raised inner edge (highlight at the top and the
//!   left, shadow at the bottom and the right), and 1 line of face. The
//!   bottom and right lines take the corners.
//! - The title bar is inside the frame, with 1 line of face below it. At
//!   its right end, the small close button of a palette window; the tag of
//!   a sandbox is before the button, and the name of the program stops
//!   before the tag.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

/// The width of the frame, in lines.
pub const width = 4;

pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
    }
};

pub const Color = enum { outline, highlight, face, shadow, frame };

pub const Fill = struct { color: Color, rect: Rect };

/// The frame of a notification of `w` x `h` pixels at 0, 0, with lines of
/// `unit` pixels: rectangles to fill in this order. The face is the
/// background of the notification, thus the last fill is the inside too.
pub fn fills(w: i32, h: i32, unit: i32) [6]Fill {
    const u = @max(1, unit);
    return .{
        .{ .color = .outline, .rect = .{ .x = 0, .y = 0, .width = w, .height = h } },
        .{ .color = .frame, .rect = .{ .x = u, .y = u, .width = w - 2 * u, .height = h - 2 * u } },
        .{ .color = .face, .rect = .{ .x = u, .y = u, .width = w - 3 * u, .height = h - 3 * u } },
        .{ .color = .shadow, .rect = .{ .x = 2 * u, .y = 2 * u, .width = w - 4 * u, .height = h - 4 * u } },
        .{ .color = .highlight, .rect = .{ .x = 2 * u, .y = 2 * u, .width = w - 5 * u, .height = h - 5 * u } },
        .{ .color = .face, .rect = .{ .x = 3 * u, .y = 3 * u, .width = w - 6 * u, .height = h - 6 * u } },
    };
}

// The close button.

pub const close_width = 12;
pub const close_height = 10;
/// The space between the close button and the right end of the title bar,
/// and between the tag of a sandbox and the close button, in lines.
pub const close_margin = 2;

/// A pixel of the close button.
pub const Pixel = enum { frame, shadow, face, highlight, glyph };

/// The small close button of a palette window, as the close button of
/// win-classic-theme (decoration.zig) with a smaller glyph.
///
///     .  frame       +  highlight       @  face
///     #  shadow      o  glyph (the text color)
const close_rows = [close_height]*const [close_width]u8{
    "+++++++++++.",
    "+@@@@@@@@@#.",
    "+@@oo@@oo@#.",
    "+@@@oooo@@#.",
    "+@@@@oo@@@#.",
    "+@@@oooo@@#.",
    "+@@oo@@oo@#.",
    "+@@@@@@@@@#.",
    "+##########.",
    "............",
};
/// The pressed button: the sunken edge, and the glyph one line down and
/// right.
const pressed_rows = [close_height]*const [close_width]u8{
    "...........+",
    ".#########@+",
    ".#@@@@@@@@@+",
    ".#@@oo@@oo@+",
    ".#@@@oooo@@+",
    ".#@@@@oo@@@+",
    ".#@@@oooo@@+",
    ".#@@oo@@oo@+",
    ".#@@@@@@@@@+",
    "++++++++++++",
};

/// The pixel at `x`, `y` of the close button, in lines.
pub fn close_pixel(pressed: bool, x: usize, y: usize) Pixel {
    const rows = if (pressed) &pressed_rows else &close_rows;
    return switch (rows[y][x]) {
        '.' => .frame,
        '#' => .shadow,
        '+' => .highlight,
        'o' => .glyph,
        else => .face,
    };
}

/// The close button in a title bar from `caption_x` to `caption_right`
/// (not included), at `caption_y` and `caption_h` high, with lines of
/// `unit` pixels: at the right end, centered in the height.
pub fn close_rect(caption_right: i32, caption_y: i32, caption_h: i32, unit: i32) Rect {
    const u = @max(1, unit);
    const bw = close_width * u;
    const bh = close_height * u;
    return .{
        .x = caption_right - close_margin * u - bw,
        .y = caption_y + @divFloor(caption_h - bh, 2),
        .width = bw,
        .height = bh,
    };
}

/// The smallest height of a title bar with the close button.
pub fn min_caption_height(unit: i32) i32 {
    return (close_height + 2) * @max(1, unit);
}

/// The x of the tag of a sandbox, `tag_w` wide, before the close button at
/// `close_x`, with lines of `unit` pixels. null: it does not fit after
/// `title_x`, the start of the name of the program.
pub fn tag_x(close_x: i32, tag_w: i32, title_x: i32, unit: i32) ?i32 {
    const x = close_x - close_margin * @max(1, unit) - tag_w;
    return if (x < title_x) null else x;
}


/// The color at `x`, `y` after the fills of `fills`.
fn color_at(list: [6]Fill, x: i32, y: i32) ?Color {
    var result: ?Color = null;
    for (list) |f| {
        if (f.rect.contains(x, y)) result = f.color;
    }
    return result;
}

test "fills: the outline, the raised outer and inner edges, the face" {
    const f = fills(100, 50, 1);
    // The outline all around.
    try testing.expectEqual(Color.outline, color_at(f, 0, 0).?);
    try testing.expectEqual(Color.outline, color_at(f, 99, 49).?);
    try testing.expectEqual(Color.outline, color_at(f, 50, 49).?);
    // The outer edge: face at the top and the left, frame at the bottom and
    // the right, with the corners.
    try testing.expectEqual(Color.face, color_at(f, 1, 1).?);
    try testing.expectEqual(Color.face, color_at(f, 50, 1).?);
    try testing.expectEqual(Color.face, color_at(f, 1, 25).?);
    try testing.expectEqual(Color.frame, color_at(f, 98, 1).?);
    try testing.expectEqual(Color.frame, color_at(f, 1, 48).?);
    try testing.expectEqual(Color.frame, color_at(f, 98, 48).?);
    // The inner edge: highlight at the top and the left, shadow at the
    // bottom and the right.
    try testing.expectEqual(Color.highlight, color_at(f, 2, 2).?);
    try testing.expectEqual(Color.highlight, color_at(f, 50, 2).?);
    try testing.expectEqual(Color.shadow, color_at(f, 97, 2).?);
    try testing.expectEqual(Color.shadow, color_at(f, 2, 47).?);
    try testing.expectEqual(Color.shadow, color_at(f, 97, 47).?);
    // Inside: the face, the background.
    try testing.expectEqual(Color.face, color_at(f, 3, 3).?);
    try testing.expectEqual(Color.face, color_at(f, 96, 46).?);
    try testing.expectEqual(Color.face, color_at(f, 50, 25).?);
}

test "fills: the lines are as wide as the scale" {
    const f = fills(200, 100, 2);
    try testing.expectEqual(Color.outline, color_at(f, 1, 1).?);
    try testing.expectEqual(Color.face, color_at(f, 3, 3).?);
    try testing.expectEqual(Color.highlight, color_at(f, 5, 5).?);
    try testing.expectEqual(Color.face, color_at(f, 6, 6).?);
    try testing.expectEqual(Color.shadow, color_at(f, 194, 50).?);
    try testing.expectEqual(Color.frame, color_at(f, 196, 50).?);
    try testing.expectEqual(Color.outline, color_at(f, 198, 50).?);
}

test "close_pixel: a raised button with a glyph, sunken when pressed" {
    try testing.expectEqual(Pixel.highlight, close_pixel(false, 0, 0));
    try testing.expectEqual(Pixel.frame, close_pixel(false, 11, 9));
    try testing.expectEqual(Pixel.shadow, close_pixel(false, 10, 8));
    try testing.expectEqual(Pixel.glyph, close_pixel(false, 3, 2));
    try testing.expectEqual(Pixel.face, close_pixel(false, 3, 3));
    try testing.expectEqual(Pixel.frame, close_pixel(true, 0, 0));
    try testing.expectEqual(Pixel.highlight, close_pixel(true, 11, 9));
    // The glyph moves one line down and right.
    try testing.expectEqual(Pixel.glyph, close_pixel(true, 4, 3));
    try testing.expectEqual(Pixel.face, close_pixel(true, 3, 2));
    // The same glyph in the two buttons.
    for ([_]bool{ false, true }) |pressed| {
        var glyphs: usize = 0;
        for (0..close_height) |y| for (0..close_width) |x| {
            if (close_pixel(pressed, x, y) == .glyph) glyphs += 1;
        };
        try testing.expectEqual(@as(usize, 18), glyphs);
    }
}

test "close_rect: at the right end of the title bar, centered in its height" {
    const r = close_rect(416, 4, 16, 1);
    try testing.expectEqual(Rect{ .x = 416 - 2 - 12, .y = 7, .width = 12, .height = 10 }, r);
    try testing.expect(r.y + r.height <= 4 + 16);
    const r2 = close_rect(832, 8, 32, 2);
    try testing.expectEqual(Rect{ .x = 832 - 4 - 24, .y = 14, .width = 24, .height = 20 }, r2);
    try testing.expectEqual(@as(i32, 12), min_caption_height(1));
}

test "tag_x: before the close button, never over it" {
    const r = close_rect(416, 4, 16, 1);
    const x = tag_x(r.x, 40, 8, 1).?;
    try testing.expectEqual(@as(i32, r.x - 2 - 40), x);
    try testing.expect(x + 40 < r.x);
    // A tag wider than the space after the name: no tag.
    try testing.expectEqual(@as(?i32, null), tag_x(r.x, 400, 8, 1));
}
