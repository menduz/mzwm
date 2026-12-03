//! The colors of a notification, without Wayland objects. notify_view.zig
//! draws with them. Refer to doc/dunst.md, section 1.3.
//!
//! - A low or a normal notification has the colors of the theme.
//! - A critical notification flashes as a widget of the bar with the classes
//!   "blink" and "badge" (widget_class.zig), at the same time: in the phase
//!   on, the fill is the color `critical` of `bar.widget_colors` and the
//!   text is `badge_text`; in the phase off, it has the colors of the theme.
//!   The border is the fill nearer to white.
//! - After the pointer was on a critical notification once (`seen`), it does
//!   not flash again: the colors of the theme, with the border of the alert.
//! - A color of a hint of the client wins over the two phases.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

const constants = @import("notify_constants.zig");
const text = @import("notify_text.zig");
const queue = @import("notify_queue.zig");


pub const Colors = struct { bg: u32, fg: u32, frame: u32, highlight: u32 };

/// The colors of the flashing of the bar (widget_class.Colors).
pub const Alert = struct { fill: u32, text: u32 };


/// The colors of a notification of `urgency` with the hints `hints`.
/// `seen`: the pointer was on it. `themed`: the colors of a low or normal
/// notification. `blink_on`: the phase of the flashing.
pub fn of(urgency: queue.Urgency, seen: bool, hints: queue.Colors, themed: Colors, alert: Alert, blink_on: bool) Colors {
    var c = themed;
    const alert_frame = text.lighten(alert.fill, constants.frame_lighten_percent);
    if (urgency == .critical) {
        if (seen) {
            c.frame = alert_frame;
        } else if (blink_on) c = .{
            .bg = alert.fill,
            .fg = alert.text,
            .frame = alert_frame,
            .highlight = themed.highlight,
        };
    }
    if (hints.bg) |v| c.bg = v;
    if (hints.fg) |v| c.fg = v;
    if (hints.frame) |v| c.frame = v;
    if (hints.highlight) |v| c.highlight = v;
    return c;
}


const test_themed: Colors = .{ .bg = 0x0e1419ff, .fg = 0xa1a1a1ff, .frame = 0xa1a1a1ff, .highlight = 0xf29718ff };
const test_alert: Alert = .{ .fill = 0xff3333ff, .text = 0xffffffff };

test "a normal notification has the colors of the theme in the two phases" {
    try testing.expectEqual(test_themed, of(.normal, false, .{}, test_themed, test_alert, true));
    try testing.expectEqual(test_themed, of(.low, true, .{}, test_themed, test_alert, false));
}

test "a critical notification flashes between the alert and the theme" {
    const on = of(.critical, false, .{}, test_themed, test_alert, true);
    try testing.expectEqual(@as(u32, 0xff3333ff), on.bg);
    try testing.expectEqual(@as(u32, 0xffffffff), on.fg);
    try testing.expectEqual(@as(u32, 0xff7070ff), on.frame);
    try testing.expectEqual(test_themed.highlight, on.highlight);
    try testing.expectEqual(test_themed, of(.critical, false, .{}, test_themed, test_alert, false));
}

test "a critical notification that the pointer was on: the theme with the border of the alert" {
    for ([_]bool{ true, false }) |phase| {
        const c = of(.critical, true, .{}, test_themed, test_alert, phase);
        try testing.expectEqual(test_themed.bg, c.bg);
        try testing.expectEqual(test_themed.fg, c.fg);
        try testing.expectEqual(@as(u32, 0xff7070ff), c.frame);
    }
}

test "a hint of the client wins over the two phases" {
    const hints: queue.Colors = .{ .bg = 0x2040ffff };
    try testing.expectEqual(@as(u32, 0x2040ffff), of(.critical, false, hints, test_themed, test_alert, true).bg);
    try testing.expectEqual(@as(u32, 0x2040ffff), of(.critical, false, hints, test_themed, test_alert, false).bg);
    try testing.expectEqual(@as(u32, 0xffffffff), of(.critical, false, hints, test_themed, test_alert, true).fg);
    try testing.expectEqual(@as(u32, 0x2040ffff), of(.critical, true, hints, test_themed, test_alert, true).bg);
}
