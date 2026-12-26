//! The mark of a selected tag in the bar, in the place of the label: a
//! square, in every layout. It covers the place of a digit and a margin on
//! each side. The corners are square.
//!
//! bar.zig draws the mark. `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;


/// The height of a digit for a font of `font_height` pixels: two thirds of
/// the height, as in Terminus.
pub fn digit_height(font_height: i32) i32 {
    return @max(1, @divFloor(font_height * 2 + 1, 3));
}


/// The place of the square, from the top of the text.
pub const Place = struct {
    top: i32,
    side: i32,
};


/// The square covers the place of a digit, on the baseline at `ascent`, and
/// `margin` pixels more on each side.
pub fn place(font_height: i32, ascent: i32, margin: i32) Place {
    const digit = digit_height(font_height);
    return .{ .top = ascent - digit - margin, .side = digit + 2 * margin };
}


test "digit_height: the height of a digit of Terminus" {
    try testing.expectEqual(@as(i32, 8), digit_height(12));
    try testing.expectEqual(@as(i32, 12), digit_height(18));
    try testing.expectEqual(@as(i32, 16), digit_height(24));
    try testing.expectEqual(@as(i32, 1), digit_height(1));
}

test "place: the digit and the margin on each side" {
    // Terminus at scale 1: the digit is on rows 2 to 9 of the text, the
    // square on rows 1 to 10.
    try testing.expectEqual(Place{ .top = 1, .side = 10 }, place(12, 10, 1));
    // At scale 2, the margin is 2 pixels.
    try testing.expectEqual(Place{ .top = 2, .side = 20 }, place(24, 20, 2));
}
