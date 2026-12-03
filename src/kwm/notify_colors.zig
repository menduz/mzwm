//! The colors of a notification, without Wayland objects. notify_view.zig
//! draws with them. Refer to doc/dunst.md, section 1.3.
//!
//! - A low or a normal notification has the color of the title bar of the
//!   theme as its background.
//! - A critical notification flashes as a widget of the bar with the classes
//!   "blink" and "badge" (widget_class.zig), at the same time: in the phase
//!   on, the background is the color `critical` of `bar.widget_colors`; in
//!   the phase off, it has the background of the theme. The outline of the
//!   frame is the alert color nearer to white.
//! - After the pointer was on a critical notification once (`seen`), it does
//!   not flash again: the background of the theme, with the outline of the
//!   alert.
//! - A color of a hint of the client wins over the two phases.
//! - The background is the base color of the notification: the text, the
//!   outline (the frame color), the 3D edges of the frame, the buttons and
//!   the progress bar, and the title bar come from it (`palette`), as
//!   win-classic-theme makes its 3D edges from the window color. The text is
//!   black or white, the one with more contrast.
//! - The progress has the accent color of the bar (`bar.widget_colors`),
//!   the color of the media and the sleep widgets.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

const constants = @import("notify_constants.zig");
const text = @import("notify_text.zig");
const queue = @import("notify_queue.zig");


pub const Colors = struct { bg: u32, fg: u32, frame: u32, highlight: u32 };


/// The colors of a notification of `urgency` with the hints `hints`.
/// `seen`: the pointer was on it. `base`: the background of a low or normal
/// notification. `accent`: the progress. `alert`: the background of a
/// flashing critical notification. `blink_on`: the phase of the flashing.
pub fn of(urgency: queue.Urgency, seen: bool, hints: queue.Colors, base: u32, accent: u32, alert: u32, blink_on: bool) Colors {
    var bg = base;
    var frame = edge(base, frame_percent, 0);
    if (urgency == .critical) {
        const alert_frame = text.lighten(alert, constants.frame_lighten_percent);
        if (seen) {
            frame = alert_frame;
        } else if (blink_on) {
            bg = alert;
            frame = alert_frame;
        }
    }
    if (hints.bg) |v| {
        bg = v;
        if (urgency != .critical) frame = edge(v, frame_percent, 0);
    }
    return .{
        .bg = bg,
        .fg = hints.fg orelse contrast(bg),
        .frame = hints.frame orelse frame,
        .highlight = hints.highlight orelse accent,
    };
}


/// The colors that come from the background of a notification.
pub const Palette = struct {
    /// The 3D edges, as `.border.raised` of the configuration: the face of a
    /// button is the background.
    face: u32,
    highlight: u32,
    shadow: u32,
    frame: u32,
    /// The text on the background.
    text: u32,
    /// The title bar: a gradient from `caption_start` at the left to
    /// `caption_end` at the right (the background nearer to white), and the
    /// text on it.
    caption_start: u32,
    caption_end: u32,
    caption_text: u32,
};

pub fn palette(bg: u32) Palette {
    const shadow = edge(bg, 70, 0);
    return .{
        .face = bg,
        .highlight = edge(bg, 130, 25),
        .shadow = shadow,
        .frame = edge(bg, frame_percent, 0),
        .text = contrast(bg),
        .caption_start = shadow,
        .caption_end = text.lighten(bg, constants.frame_lighten_percent),
        .caption_text = contrast(shadow),
    };
}


/// The frame, the dark edge: each channel × 0.35.
const frame_percent = 35;

/// Each channel of `color` (0xRRGGBBAA) times `percent` / 100, plus `gain`,
/// at most 255: the 3D edges of win-classic-theme (scheme.nix: the
/// highlight is 130% + 25, the shadow 70%).
pub fn edge(color: u32, percent: u32, gain: u32) u32 {
    var result: u32 = color & 0xff;
    var shift: u5 = 24;
    while (true) : (shift -= 8) {
        const c = (color >> shift) & 0xff;
        const v: u32 = @min(255, @min(255, c * percent / 100) + gain);
        result |= v << shift;
        if (shift == 8) break;
    }
    return result;
}


/// Black or white, the one with more contrast on `color` (the contrast
/// ratio of WCAG 2).
pub fn contrast(color: u32) u32 {
    const l = luminance(color);
    // (1 + 0.05) / (l + 0.05) >= (l + 0.05) / (0 + 0.05)
    return if ((l + 0.05) * (l + 0.05) <= 1.05 * 0.05) 0xffffffff else 0x000000ff;
}

/// The relative luminance of WCAG 2, 0 to 1.
fn luminance(color: u32) f64 {
    const weights = [3]f64{ 0.2126, 0.7152, 0.0722 };
    var sum: f64 = 0;
    for (weights, 0..) |weight, i| {
        const shift: u5 = @intCast(24 - 8 * i);
        const c = @as(f64, @floatFromInt((color >> shift) & 0xff)) / 255.0;
        const linear = if (c <= 0.04045) c / 12.92 else std.math.pow(f64, (c + 0.055) / 1.055, 2.4);
        sum += weight * linear;
    }
    return sum;
}


const test_base = 0x0e1419ff;
const test_accent = 0xf29718ff;
const test_alert = 0xff3333ff;

test "a normal notification: the base color, the text with contrast, the outline of the frame color" {
    const c = of(.normal, false, .{}, test_base, test_accent, test_alert, true);
    try testing.expectEqual(Colors{ .bg = test_base, .fg = 0xffffffff, .frame = 0x040708ff, .highlight = test_accent }, c);
    try testing.expectEqual(c, of(.low, true, .{}, test_base, test_accent, test_alert, false));
}

test "a critical notification flashes between the alert and the base color" {
    const on = of(.critical, false, .{}, test_base, test_accent, test_alert, true);
    try testing.expectEqual(@as(u32, 0xff3333ff), on.bg);
    try testing.expectEqual(@as(u32, 0x000000ff), on.fg);
    try testing.expectEqual(@as(u32, 0xff7070ff), on.frame);
    try testing.expectEqual(@as(u32, test_accent), on.highlight);
    try testing.expectEqual(of(.normal, false, .{}, test_base, test_accent, test_alert, true), of(.critical, false, .{}, test_base, test_accent, test_alert, false));
}

test "a critical notification that the pointer was on: the base color with the outline of the alert" {
    for ([_]bool{ true, false }) |phase| {
        const c = of(.critical, true, .{}, test_base, test_accent, test_alert, phase);
        try testing.expectEqual(@as(u32, test_base), c.bg);
        try testing.expectEqual(@as(u32, 0xffffffff), c.fg);
        try testing.expectEqual(@as(u32, 0xff7070ff), c.frame);
    }
}

test "a hint of the client wins over the two phases" {
    const hints: queue.Colors = .{ .bg = 0x2040ffff };
    try testing.expectEqual(@as(u32, 0x2040ffff), of(.critical, false, hints, test_base, test_accent, test_alert, true).bg);
    try testing.expectEqual(@as(u32, 0x2040ffff), of(.critical, false, hints, test_base, test_accent, test_alert, false).bg);
    try testing.expectEqual(@as(u32, 0x2040ffff), of(.critical, true, hints, test_base, test_accent, test_alert, true).bg);
    // The text and the outline come from the background of the hint.
    const normal = of(.normal, false, hints, test_base, test_accent, test_alert, true);
    try testing.expectEqual(@as(u32, 0xffffffff), normal.fg);
    try testing.expectEqual(edge(0x2040ffff, frame_percent, 0), normal.frame);
    const all: queue.Colors = .{ .bg = 0x2040ffff, .fg = 0x123456ff, .frame = 0x654321ff, .highlight = 0x00ff00ff };
    try testing.expectEqual(Colors{ .bg = 0x2040ffff, .fg = 0x123456ff, .frame = 0x654321ff, .highlight = 0x00ff00ff }, of(.normal, false, all, test_base, test_accent, test_alert, true));
}

test "edge: the 3D edges of win-classic-theme" {
    // Windows Standard: the face #c0c0c0 gives #ffffff and #868686.
    try testing.expectEqual(@as(u32, 0xffffffff), edge(0xc0c0c0ff, 130, 25));
    try testing.expectEqual(@as(u32, 0x868686ff), edge(0xc0c0c0ff, 70, 0));
    // "dark": the title color #6c2525.
    try testing.expectEqual(@as(u32, 0xa54949ff), edge(0x6c2525ff, 130, 25));
    try testing.expectEqual(@as(u32, 0x4b1919ff), edge(0x6c2525ff, 70, 0));
    try testing.expectEqual(@as(u32, 0x250c0cff), edge(0x6c2525ff, 35, 0));
}

test "contrast: black on light colors, white on dark colors" {
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xffffffff));
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xc0c0c0ff));
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xffe0a8ff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x000000ff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x0a246aff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x6c2525ff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x336699ff));
}

test "palette: the 3D edges, the text and the title bar from the background" {
    const p = palette(0x6c2525ff);
    try testing.expectEqual(@as(u32, 0x6c2525ff), p.face);
    try testing.expectEqual(@as(u32, 0xa54949ff), p.highlight);
    try testing.expectEqual(@as(u32, 0x4b1919ff), p.shadow);
    try testing.expectEqual(@as(u32, 0x250c0cff), p.frame);
    try testing.expectEqual(@as(u32, 0xffffffff), p.text);
    try testing.expectEqual(p.shadow, p.caption_start);
    try testing.expectEqual(text.lighten(0x6c2525ff, constants.frame_lighten_percent), p.caption_end);
    try testing.expectEqual(@as(u32, 0xffffffff), p.caption_text);
    const light = palette(0xc0c0c0ff);
    try testing.expectEqual(@as(u32, 0x000000ff), light.text);
    try testing.expectEqual(@as(u32, 0x434343ff), light.frame);
}
