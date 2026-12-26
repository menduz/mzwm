//! The spinner of a busy window (FEATURES.md AC8), in place of the icon of
//! its program: a ring of balls, one bright ball with a tail that goes
//! around it, as the throbber of the tabs of Firefox 3. The caller gives
//! the bright ball (activity.spinner_frame) and redraws at each step.
//!
//! The canvas is `anytype` with `fill(x, y, w, h, rgba)` that blends the
//! alpha of the color (pixman_canvas.zig in kwm, canvas.zig of the
//! playground). The coordinates are physical pixels. This file has no
//! Wayland objects: `zig build test` runs its tests, and the wasm of the
//! playground has it.

const std = @import("std");
const testing = std.testing;

/// The balls of the ring.
pub const balls: usize = 8;

/// The opacity of each ball, in percent, from the bright ball back along
/// the tail; the other balls have the last value.
const tail = [_]u32{ 100, 70, 45, 30, 20 };

/// The opacity in percent of the ball `ball` when the bright ball is
/// `frame`: the balls behind the bright one fade.
pub fn opacity(ball: usize, frame: usize) u32 {
    const behind = (frame + balls - ball % balls) % balls;
    return if (behind < tail.len) tail[behind] else tail[tail.len - 1];
}

/// The color 0xRRGGBBAA with its alpha scaled by `percent`.
pub fn faded(rgba: u32, percent: u32) u32 {
    const a = rgba & 0xff;
    return (rgba & 0xffffff00) | (a * percent / 100);
}

/// The center of the ball `ball` and the radius of the balls, in 16ths of
/// a pixel, for a spinner of `size` pixels. The first ball is at the top,
/// and the balls go clockwise.
pub fn ball_center(size: i32, ball: usize) struct { x: i32, y: i32, r: i32 } {
    const s: f32 = @floatFromInt(size * 16);
    const r = s / 8.5;
    const ring = s / 2 - r - 8;
    const angle = @as(f32, @floatFromInt(ball)) * (2 * std.math.pi / @as(f32, @floatFromInt(balls)));
    return .{
        .x = @intFromFloat(@round(s / 2 + ring * @sin(angle))),
        .y = @intFromFloat(@round(s / 2 - ring * @cos(angle))),
        .r = @intFromFloat(@round(r)),
    };
}

/// Draw the spinner of `size` pixels with its top left corner at (`x`,
/// `y`), the ball `frame` bright, in the color `rgba`. Each pixel of a ball
/// gets the part of it that the ball covers (4 × 4 samples), so the small
/// balls are round.
pub fn draw(canvas: anytype, x: i32, y: i32, size: i32, frame: usize, rgba: u32) void {
    if (size <= 0) return;
    for (0..balls) |ball| {
        const c = ball_center(size, ball);
        const color = faded(rgba, opacity(ball, frame));
        const x0 = @divFloor(c.x - c.r, 16);
        const x1 = @divFloor(c.x + c.r, 16);
        const y0 = @divFloor(c.y - c.r, 16);
        const y1 = @divFloor(c.y + c.r, 16);
        var py = y0;
        while (py <= y1) : (py += 1) {
            var px = x0;
            while (px <= x1) : (px += 1) {
                const cover = coverage(c.x, c.y, c.r, px, py);
                if (cover == 0) continue;
                canvas.fill(x + px, y + py, 1, 1, faded(color, cover * 100 / 16));
            }
        }
    }
}

/// The samples of the pixel (`px`, `py`), of 16, in the disc at (`cx`,
/// `cy`) with the radius `r` (in 16ths of a pixel).
fn coverage(cx: i32, cy: i32, r: i32, px: i32, py: i32) u32 {
    var n: u32 = 0;
    for (0..4) |sy| for (0..4) |sx| {
        const dx = px * 16 + @as(i32, @intCast(sx)) * 4 + 2 - cx;
        const dy = py * 16 + @as(i32, @intCast(sy)) * 4 + 2 - cy;
        if (dx * dx + dy * dy <= r * r) n += 1;
    };
    return n;
}


test "opacity: the bright ball, its tail, the rest" {
    try testing.expectEqual(@as(u32, 100), opacity(3, 3));
    try testing.expectEqual(@as(u32, 70), opacity(2, 3));
    try testing.expectEqual(@as(u32, 20), opacity(4, 3));
    // Around the end of the ring.
    try testing.expectEqual(@as(u32, 70), opacity(7, 0));
}

test "faded: the alpha scales" {
    try testing.expectEqual(@as(u32, 0x1122337f), faded(0x112233ff, 50));
    try testing.expectEqual(@as(u32, 0x11223300), faded(0x112233ff, 0));
}

test "ball_center: the first ball at the top, the third one at the right" {
    const top = ball_center(16, 0);
    try testing.expectEqual(@as(i32, 128), top.x);
    try testing.expect(top.y < 64);
    const right = ball_center(16, 2);
    try testing.expect(right.x > 192 and right.y == 128);
}

const TestCanvas = struct {
    pixels: [16][16]u32 = @splat(@splat(0)),
    outside: bool = false,

    pub fn fill(self: *TestCanvas, x: i32, y: i32, w: i32, h: i32, rgba: u32) void {
        std.debug.assert(w == 1 and h == 1);
        if (x < 0 or y < 0 or x >= 16 or y >= 16) {
            self.outside = true;
            return;
        }
        self.pixels[@intCast(y)][@intCast(x)] = rgba;
    }
};

test "draw: the balls stay in the square, the bright ball is the most opaque" {
    var c: TestCanvas = .{};
    draw(&c, 0, 0, 16, 0, 0x000000ff);
    try testing.expect(!c.outside);
    // The center of the square is empty: a ring.
    try testing.expectEqual(@as(u32, 0), c.pixels[8][8]);
    // The center of the bright ball (at the top) is opaque, the center of
    // the opposite ball is faint.
    const top = ball_center(16, 0);
    const bottom = ball_center(16, 4);
    const a_top = c.pixels[@intCast(@divFloor(top.y, 16))][@intCast(@divFloor(top.x, 16))] & 0xff;
    const a_bottom = c.pixels[@intCast(@divFloor(bottom.y, 16))][@intCast(@divFloor(bottom.x, 16))] & 0xff;
    try testing.expect(a_top > 200 and a_bottom < 60 and a_bottom > 0);
}
