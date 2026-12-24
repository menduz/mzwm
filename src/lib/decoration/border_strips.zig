//! The strips of the border of a window, without Wayland objects: where each
//! line of the raised border (the window border style of Windows) and of
//! the flat border goes, around a window and its title bar. raised_border.zig
//! draws each strip with a solid color surface; the playground
//! (src/playground/) draws the same strips on its canvas. `zig build test`
//! runs the tests below.

const std = @import("std");
const testing = std.testing;

const palette = @import("../theme/palette.zig");


/// The strips, from the bottom of the stack to the top. The strips of the
/// bottom and right lines are above the others, thus they take the corners.
pub const Kind = enum {
    outline_top,
    outline_bottom,
    outline_left,
    outline_right,
    fill_top,
    fill_bottom,
    fill_left,
    fill_right,
    face_top,
    face_left,
    highlight_top,
    highlight_left,
    shadow_bottom,
    shadow_right,
    frame_bottom,
    frame_right,
};

pub const count = @typeInfo(Kind).@"enum".field_names.len;


/// A strip: its place in the decoration (the window with its border and its
/// title bar, from the top left corner of the border) and its color.
pub const Strip = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    color: u32,
};


/// The size of the decoration of a window of `width` x `height` with a
/// border of `border` and a title bar of `top`.
pub fn size(width: i32, height: i32, border: i32, top: i32) struct { i32, i32 } {
    return .{ width + 2 * border, height + top + 2 * border };
}


/// The strip `kind` of the raised border around a window of `width` x
/// `height` and its title bar (`top`), with the width `border`. The outline
/// uses the outside pixel, with a border of 3 pixels or more and `outline`;
/// the edges are inside the outline, and the face fills the rest to the
/// window. A border of 1 pixel has only the outer edge; a border of 2 pixels
/// has the two edges. null: the strip is not needed.
pub fn raised(kind: Kind, width: i32, height: i32, border: i32, top: i32, outline: bool, bevel: palette.Bevel) ?Strip {
    const w, const h = size(width, height, border, top);
    const o: i32 = if (border >= 3 and outline) 1 else 0;
    const ew = w - 2 * o;
    const eh = h - 2 * o;
    const e = o + 2;
    const fill = border - e;

    const x: i32, const y: i32, const sw: i32, const sh: i32, const color: u32 = switch (kind) {
        .outline_top => .{ 0, 0, w, 1, bevel.outline },
        .outline_bottom => .{ 0, h - 1, w, 1, bevel.outline },
        .outline_left => .{ 0, 1, 1, h - 2, bevel.outline },
        .outline_right => .{ w - 1, 1, 1, h - 2, bevel.outline },
        .fill_top => .{ e, e, w - 2 * e, fill, bevel.face },
        .fill_bottom => .{ e, h - border, w - 2 * e, fill, bevel.face },
        .fill_left => .{ e, border, fill, h - 2 * border, bevel.face },
        .fill_right => .{ w - border, border, fill, h - 2 * border, bevel.face },
        .face_top => .{ o, o, ew, 1, bevel.face },
        .face_left => .{ o, o, 1, eh, bevel.face },
        .highlight_top => .{ o + 1, o + 1, ew - 2, 1, bevel.highlight },
        .highlight_left => .{ o + 1, o + 1, 1, eh - 2, bevel.highlight },
        .shadow_bottom => .{ o + 1, o + eh - 2, ew - 2, 1, bevel.shadow },
        .shadow_right => .{ o + ew - 2, o + 1, 1, eh - 2, bevel.shadow },
        .frame_bottom => .{ o, o + eh - 1, ew, 1, bevel.frame },
        .frame_right => .{ o + ew - 1, o, 1, eh, bevel.frame },
    };
    const needed = switch (kind) {
        .outline_top, .outline_bottom, .outline_left, .outline_right => o > 0,
        .fill_top, .fill_bottom, .fill_left, .fill_right => fill > 0,
        .highlight_top, .highlight_left, .shadow_bottom, .shadow_right => border >= 2,
        else => border >= 1,
    };
    if (!needed or sw <= 0 or sh <= 0) return null;
    return .{ .x = x, .y = y, .width = sw, .height = sh, .color = color };
}


/// The strip `kind` of the flat border: one band of `color`, `border` pixels
/// wide, in the four outline strips. null: the strip is not needed.
pub fn flat(kind: Kind, width: i32, height: i32, border: i32, top: i32, color: u32) ?Strip {
    if (border <= 0) return null;
    const w, const h = size(width, height, border, top);
    return switch (kind) {
        .outline_top => .{ .x = 0, .y = 0, .width = w, .height = border, .color = color },
        .outline_bottom => .{ .x = 0, .y = h - border, .width = w, .height = border, .color = color },
        .outline_left => .{ .x = 0, .y = border, .width = border, .height = h - 2 * border, .color = color },
        .outline_right => .{ .x = w - border, .y = border, .width = border, .height = h - 2 * border, .color = color },
        else => null,
    };
}


// The tests.

const test_bevel: palette.Bevel = .{
    .face = 0xc0c0c0ff,
    .highlight = 0xffffffff,
    .shadow = 0x808080ff,
    .frame = 0x000000ff,
    .outline = 0x000080ff,
};

/// The decoration of `w` x `h` after the strips of the raised border, one
/// character for a pixel: `.` nothing, `O` outline, `F` face, `W` highlight,
/// `S` shadow, `K` frame.
fn paint(comptime w: usize, comptime h: usize, width: i32, height: i32, border: i32, top: i32, outline: bool) [h][w]u8 {
    var grid: [h][w]u8 = undefined;
    for (&grid) |*row| @memset(row, '.');
    for (0..count) |i| {
        const s = raised(@enumFromInt(i), width, height, border, top, outline, test_bevel) orelse continue;
        var y: i32 = s.y;
        while (y < s.y + s.height) : (y += 1) {
            var x: i32 = s.x;
            while (x < s.x + s.width) : (x += 1) {
                grid[@intCast(y)][@intCast(x)] = switch (s.color) {
                    test_bevel.outline => 'O',
                    test_bevel.face => 'F',
                    test_bevel.highlight => 'W',
                    test_bevel.shadow => 'S',
                    test_bevel.frame => 'K',
                    else => '?',
                };
            }
        }
    }
    return grid;
}

test "raised: a border of 3 with the outline around a window of 4 x 2 with a title bar of 1" {
    // The outline outside, the face and the highlight at the top and the
    // left, the shadow and the frame at the bottom and the right (they take
    // the corners), and the window with its title bar inside.
    const grid = paint(10, 9, 4, 2, 3, 1, true);
    const expected = [_]*const [10]u8{
        "OOOOOOOOOO",
        "OFFFFFFFKO",
        "OFWWWWWSKO",
        "OFW....SKO",
        "OFW....SKO",
        "OFW....SKO",
        "OFSSSSSSKO",
        "OKKKKKKKKO",
        "OOOOOOOOOO",
    };
    for (expected, grid) |want, row| try testing.expectEqualStrings(want, &row);
}

test "raised: without the outline the face takes its pixel; a border of 1 has only the outer edge" {
    // The face fills the pixel of the outline and the third pixel of the
    // border, between the edges and the window.
    const grid = paint(10, 9, 4, 2, 3, 1, false);
    try testing.expectEqualStrings("FFFFFFFFFK", &grid[0]);
    try testing.expectEqualStrings("FWWWWWWWSK", &grid[1]);
    try testing.expectEqualStrings("FWFFFFFFSK", &grid[2]);
    try testing.expectEqualStrings("FWF....FSK", &grid[3]);
    try testing.expectEqualStrings("FSSSSSSSSK", &grid[7]);
    try testing.expectEqualStrings("KKKKKKKKKK", &grid[8]);
    const one = paint(6, 5, 4, 2, 1, 1, true);
    try testing.expectEqualStrings("FFFFFK", &one[0]);
    try testing.expectEqualStrings("F....K", &one[2]);
    try testing.expectEqualStrings("KKKKKK", &one[4]);
    // The outline needs a border of 3 pixels.
    try testing.expectEqual(@as(?Strip, null), raised(.outline_top, 4, 2, 2, 1, true, test_bevel));
    // No border: nothing.
    for (0..count) |i| try testing.expectEqual(@as(?Strip, null), raised(@enumFromInt(i), 4, 2, 0, 1, true, test_bevel));
}

test "flat: one band in the four outline strips" {
    const w, const h = size(4, 2, 2, 1);
    try testing.expectEqual(@as(i32, 8), w);
    try testing.expectEqual(@as(i32, 7), h);
    try testing.expectEqual(Strip{ .x = 0, .y = 0, .width = 8, .height = 2, .color = 1 }, flat(.outline_top, 4, 2, 2, 1, 1).?);
    try testing.expectEqual(Strip{ .x = 0, .y = 5, .width = 8, .height = 2, .color = 1 }, flat(.outline_bottom, 4, 2, 2, 1, 1).?);
    try testing.expectEqual(Strip{ .x = 0, .y = 2, .width = 2, .height = 3, .color = 1 }, flat(.outline_left, 4, 2, 2, 1, 1).?);
    try testing.expectEqual(Strip{ .x = 6, .y = 2, .width = 2, .height = 3, .color = 1 }, flat(.outline_right, 4, 2, 2, 1, 1).?);
    try testing.expectEqual(@as(?Strip, null), flat(.face_top, 4, 2, 2, 1, 1));
    try testing.expectEqual(@as(?Strip, null), flat(.outline_top, 4, 2, 0, 1, 1));
}
