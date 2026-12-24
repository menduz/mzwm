//! The frame and the title bar of a notification, as a palette window of
//! Windows, without Wayland objects. notify/view.zig draws them. Refer to
//! doc/dunst.md, section 7.
//!
//! - The frame: the window border of Windows (raised_border.zig), without
//!   an outline: a raised outer edge (face at the top and the left, frame
//!   at the bottom and the right) and a raised inner edge (highlight at the
//!   top and the left, shadow at the bottom and the right), in the colors of
//!   a window of the theme. The bottom and right lines take the corners.
//! - The title row is inside the frame, as the title bar of a window
//!   (notify_colors.title_at). At its right end, the small close button of
//!   a palette window; the tag of a sandbox is before the button, and the
//!   name of the program stops before the tag.
//! - The timeout bar: the last lines inside the frame, as wide as the
//!   inside of the frame (`countdown_width`). The time that stays of the
//!   timeout is the text color from the left; the time that went shows the
//!   body. A notification without a timeout has a full bar. While the
//!   pointer is on a notification, all bars halt
//!   (notify_queue.Queue.elapsed).
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

/// The width of the frame, in lines: the two edges.
pub const width = 2;

pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
    }
};

pub const Color = enum { highlight, face, shadow, frame };

pub const Fill = struct { color: Color, rect: Rect };

/// The frame of a notification of `w` x `h` pixels at 0, 0, with lines of
/// `unit` pixels: rectangles to fill in this order. The face is the
/// background of the notification, thus the last fill is the inside too.
pub fn fills(w: i32, h: i32, unit: i32) [5]Fill {
    const u = @max(1, unit);
    return .{
        .{ .color = .frame, .rect = .{ .x = 0, .y = 0, .width = w, .height = h } },
        .{ .color = .face, .rect = .{ .x = 0, .y = 0, .width = w - u, .height = h - u } },
        .{ .color = .shadow, .rect = .{ .x = u, .y = u, .width = w - 2 * u, .height = h - 2 * u } },
        .{ .color = .highlight, .rect = .{ .x = u, .y = u, .width = w - 3 * u, .height = h - 3 * u } },
        .{ .color = .face, .rect = .{ .x = 2 * u, .y = 2 * u, .width = w - 4 * u, .height = h - 4 * u } },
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


// The timeout bar.

/// The width of the timeout bar of `line_w` pixels that is the text
/// color: the part of the timeout `timeout` that stays after
/// `elapsed` (in milliseconds). It is 0 only at the end of the timeout. A
/// timeout of 0 or less (never): all of `line_w`.
pub fn countdown_width(line_w: i32, elapsed: i64, timeout: i64) i32 {
    if (timeout <= 0 or line_w <= 0) return @max(0, line_w);
    const left = std.math.clamp(timeout - elapsed, 0, timeout);
    return @intCast(@divFloor(left * line_w + timeout - 1, timeout));
}

/// The first time after `elapsed` at which `countdown_width` changes, but
/// not before `elapsed` + `min_step`. null: it does not change again.
pub fn countdown_next(line_w: i32, elapsed: i64, timeout: i64, min_step: i64) ?i64 {
    if (timeout <= 0 or line_w <= 0) return null;
    const w = countdown_width(line_w, elapsed, timeout);
    if (w == 0) return null;
    // countdown_width < w when the time that stays is at most this.
    const left = @divFloor(@as(i64, w - 1) * timeout, line_w);
    return @max(timeout - left, elapsed + @max(1, min_step));
}


/// The color at `x`, `y` after the fills of `fills`.
fn color_at(list: [5]Fill, x: i32, y: i32) ?Color {
    var result: ?Color = null;
    for (list) |f| {
        if (f.rect.contains(x, y)) result = f.color;
    }
    return result;
}

test "fills: the raised outer and inner edges, the face" {
    const f = fills(100, 50, 1);
    // The outer edge: face at the top and the left, frame at the bottom and
    // the right, with the corners.
    try testing.expectEqual(Color.face, color_at(f, 0, 0).?);
    try testing.expectEqual(Color.face, color_at(f, 50, 0).?);
    try testing.expectEqual(Color.face, color_at(f, 0, 25).?);
    try testing.expectEqual(Color.frame, color_at(f, 99, 0).?);
    try testing.expectEqual(Color.frame, color_at(f, 0, 49).?);
    try testing.expectEqual(Color.frame, color_at(f, 99, 49).?);
    // The inner edge: highlight at the top and the left, shadow at the
    // bottom and the right.
    try testing.expectEqual(Color.highlight, color_at(f, 1, 1).?);
    try testing.expectEqual(Color.highlight, color_at(f, 50, 1).?);
    try testing.expectEqual(Color.highlight, color_at(f, 1, 25).?);
    try testing.expectEqual(Color.shadow, color_at(f, 98, 1).?);
    try testing.expectEqual(Color.shadow, color_at(f, 1, 48).?);
    try testing.expectEqual(Color.shadow, color_at(f, 98, 48).?);
    // Inside: the face, the background.
    try testing.expectEqual(Color.face, color_at(f, 2, 2).?);
    try testing.expectEqual(Color.face, color_at(f, 97, 47).?);
    try testing.expectEqual(Color.face, color_at(f, 50, 25).?);
}

test "fills: the lines are as wide as the scale" {
    const f = fills(200, 100, 2);
    try testing.expectEqual(Color.face, color_at(f, 1, 1).?);
    try testing.expectEqual(Color.highlight, color_at(f, 3, 3).?);
    try testing.expectEqual(Color.face, color_at(f, 4, 4).?);
    try testing.expectEqual(Color.shadow, color_at(f, 196, 50).?);
    try testing.expectEqual(Color.frame, color_at(f, 198, 50).?);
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

test "countdown_width: from all the width to 0 at the end of the timeout" {
    try testing.expectEqual(@as(i32, 400), countdown_width(400, 0, 30_000));
    try testing.expectEqual(@as(i32, 200), countdown_width(400, 15_000, 30_000));
    // A part of a pixel stays: the line goes only at the end.
    try testing.expectEqual(@as(i32, 1), countdown_width(400, 29_999, 30_000));
    try testing.expectEqual(@as(i32, 0), countdown_width(400, 30_000, 30_000));
    try testing.expectEqual(@as(i32, 0), countdown_width(400, 40_000, 30_000));
    // Before the start (a clock of the view before the update): full.
    try testing.expectEqual(@as(i32, 400), countdown_width(400, -5, 30_000));
    // Never: full.
    try testing.expectEqual(@as(i32, 400), countdown_width(400, 99_000, 0));
}

test "countdown_next: the time of the next pixel, not sooner than the smallest step" {
    // 400 px in 30 s: one pixel each 75 ms.
    const next = countdown_next(400, 0, 30_000, 50).?;
    try testing.expectEqual(@as(i32, 400), countdown_width(400, next - 1, 30_000));
    try testing.expectEqual(@as(i32, 399), countdown_width(400, next, 30_000));
    try testing.expectEqual(@as(i64, 75), next);
    // Each next step is one pixel less.
    var e: i64 = 0;
    var steps: usize = 0;
    while (countdown_next(400, e, 30_000, 1)) |at| : (steps += 1) {
        try testing.expect(at > e);
        try testing.expectEqual(countdown_width(400, e, 30_000) - 1, countdown_width(400, at, 30_000));
        e = at;
    }
    try testing.expectEqual(@as(usize, 400), steps);
    try testing.expectEqual(@as(i64, 30_000), e);
    // A short timeout: the smallest step.
    try testing.expectEqual(@as(i64, 50), countdown_next(400, 0, 1500, 50).?);
    // Never, and after the end: no next time.
    try testing.expectEqual(@as(?i64, null), countdown_next(400, 0, 0, 50));
    try testing.expectEqual(@as(?i64, null), countdown_next(400, 30_000, 30_000, 50));
}

test "tag_x: before the close button, never over it" {
    const r = close_rect(416, 4, 16, 1);
    const x = tag_x(r.x, 40, 8, 1).?;
    try testing.expectEqual(@as(i32, r.x - 2 - 40), x);
    try testing.expect(x + 40 < r.x);
    // A tag wider than the space after the name: no tag.
    try testing.expectEqual(@as(?i32, null), tag_x(r.x, 400, 8, 1));
}
