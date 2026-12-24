//! The colors of a notification, without Wayland objects. notify/view.zig
//! draws with them. Refer to doc/dunst.md, section 1.3.
//!
//! - A notification has the colors of a window of a GTK theme (`Theme`):
//!   the theme of its sandbox, light or dark as the windows of the sandbox
//!   (`theme_of`), or the theme of the host.
//! - The body of a low or a normal notification has the window color of the
//!   theme (active_color_2), as the body of a dialog.
//! - The title row is the title bar of the focused window of the theme: a
//!   gradient from the left (`title_at`), the name of the program in the
//!   title text color, and the glyph of the close button in the button text
//!   color.
//! - A critical notification flashes as a widget of the bar with the classes
//!   "blink" and "badge" (widgets/class.zig), at the same time: in the phase
//!   on, the body has the color `critical` of `bar.widget_colors`; in the
//!   phase off, it has the window color.
//! - After the pointer was on a critical notification once (`seen`), it does
//!   not flash again: the window color.
//! - A color of a hint of the client wins over the two phases: one color for
//!   all the body.
//! - The text and the timeout bar have one color: black or white, the one
//!   with more contrast on the body (`contrast`).
//! - The frame, the close button, the buttons of the actions and the
//!   progress bar have the window color and the 3D edges of the theme, as
//!   the raised border of a window (`border.raised` of the configuration).
//!   They do not change with the body.
//! - The progress has the accent color of the bar (`bar.widget_colors`),
//!   the color of the media and the sleep widgets.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

const queue = @import("queue.zig");
const sandbox = @import("../sandbox.zig");
const decoration = @import("../decoration.zig");


/// The title bar of the focused window of a theme (theme.TitleColors).
pub const Title = struct {
    /// A gradient from `start` at the left to `end` at the right.
    start: u32,
    end: u32,
    /// The name of the program.
    text: u32,
    /// The glyph of the close button.
    button_text: u32,
};

/// The colors of a window of the GTK theme of a notification
/// (xfwm4/themerc).
pub const Theme = struct {
    /// The window color, the face of the 3D objects (active_color_2).
    face: u32,
    /// The 3D edges of the raised border of a window (theme.bevel_of).
    highlight: u32,
    shadow: u32,
    frame: u32,
    title: Title,
};

pub const Colors = struct {
    /// The body: one color.
    body: u32,
    /// The text and the timeout bar.
    fg: u32,
    /// The progress.
    highlight: u32,
    /// The frame, the close button, the buttons of the actions and the
    /// progress bar.
    window: Palette,
    /// The title row.
    title: Title,
};

/// A face color and its 3D edges.
pub const Palette = struct {
    /// The 3D edges, as `.border.raised` of the configuration: the face of a
    /// button is the color.
    face: u32,
    highlight: u32,
    shadow: u32,
    frame: u32,
    /// The text on the face.
    text: u32,
};


/// The GTK theme of a notification of `sb` (null: of the host): the theme of
/// the sandbox, as its windows have (sandbox.gtk_theme_of). null: the theme
/// of the host.
pub fn theme_of(sb: ?queue.Sandbox, prefer_dark: bool) ?[]const u8 {
    const s = sb orelse return null;
    return sandbox.gtk_theme_of(s.gtk_theme, s.gtk_theme_dark, prefer_dark);
}


/// The colors of a notification of `urgency` with the hints `hints`.
/// `seen`: the pointer was on it. `theme`: the colors of its GTK theme.
/// `accent`: the progress. `alert`: the body of a flashing critical
/// notification. `blink_on`: the phase of the flashing.
pub fn of(urgency: queue.Urgency, seen: bool, hints: queue.Colors, theme: Theme, accent: u32, alert: u32, blink_on: bool) Colors {
    var body = theme.face;
    if (urgency == .critical and !seen and blink_on) body = alert;
    if (hints.bg) |v| body = v;
    return .{
        .body = body,
        .fg = hints.fg orelse contrast(body),
        .highlight = hints.highlight orelse accent,
        .window = .{
            .face = theme.face,
            .highlight = theme.highlight,
            .shadow = theme.shadow,
            .frame = theme.frame,
            .text = contrast(theme.face),
        },
        .title = theme.title,
    };
}


/// The color of the title row at the column `x` of a title row of `width`
/// columns.
pub fn title_at(colors: Colors, x: i32, width: i32) u32 {
    return decoration.gradient(colors.title.start, colors.title.end, x, width);
}


/// Black or white, the one with the larger contrast ratio (WCAG 2) on
/// `color`. On equal ratios, white.
pub fn contrast(color: u32) u32 {
    const l = luminance(color);
    return if (ratio(1, l) >= ratio(l, 0)) 0xffffffff else 0x000000ff;
}

/// The contrast ratio of WCAG 2 of a light and a dark luminance.
fn ratio(light: f64, dark: f64) f64 {
    return (light + 0.05) / (dark + 0.05);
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


// The scheme "Teal" of win-classic-theme (xfwm4/themerc): the window
// color #c0c0c0, its 3D edges, and the title from #008080 to #00ccd8.
const test_theme: Theme = .{
    .face = 0xc0c0c0ff,
    .highlight = 0xffffffff,
    .shadow = 0x808080ff,
    .frame = 0x000000ff,
    .title = .{ .start = 0x008080ff, .end = 0x00ccd8ff, .text = 0xffffffff, .button_text = 0x000000ff },
};
const test_window: Palette = .{
    .face = 0xc0c0c0ff,
    .highlight = 0xffffffff,
    .shadow = 0x808080ff,
    .frame = 0x000000ff,
    .text = 0x000000ff,
};
const test_accent = 0xf29718ff;
const test_alert = 0xff3333ff;

test "a normal notification: the window colors of the theme, the text with contrast" {
    const c = of(.normal, false, .{}, test_theme, test_accent, test_alert, true);
    try testing.expectEqual(Colors{
        .body = 0xc0c0c0ff,
        .fg = 0x000000ff,
        .highlight = test_accent,
        .window = test_window,
        .title = test_theme.title,
    }, c);
    try testing.expectEqual(c, of(.low, true, .{}, test_theme, test_accent, test_alert, false));
}

test "a critical notification flashes between the alert and the window color" {
    const on = of(.critical, false, .{}, test_theme, test_accent, test_alert, true);
    try testing.expectEqual(@as(u32, test_alert), on.body);
    try testing.expectEqual(@as(u32, 0x000000ff), on.fg);
    try testing.expectEqual(@as(u32, test_accent), on.highlight);
    // The frame and the title row keep the colors of the theme.
    try testing.expectEqual(test_window, on.window);
    try testing.expectEqual(test_theme.title, on.title);
    try testing.expectEqual(of(.normal, false, .{}, test_theme, test_accent, test_alert, true), of(.critical, false, .{}, test_theme, test_accent, test_alert, false));
}

test "a critical notification that the pointer was on: the window color in the two phases" {
    for ([_]bool{ true, false }) |phase| {
        const c = of(.critical, true, .{}, test_theme, test_accent, test_alert, phase);
        try testing.expectEqual(@as(u32, 0xc0c0c0ff), c.body);
    }
}

test "a hint of the client wins over the two phases" {
    const hints: queue.Colors = .{ .bg = 0x6c2525ff };
    for ([_]bool{ true, false }) |seen| for ([_]bool{ true, false }) |phase| {
        const c = of(.critical, seen, hints, test_theme, test_accent, test_alert, phase);
        try testing.expectEqual(@as(u32, 0x6c2525ff), c.body);
        // Only the body: the frame keeps the colors of the theme.
        try testing.expectEqual(test_window, c.window);
    };
    // The text comes from the color of the hint.
    try testing.expectEqual(@as(u32, 0xffffffff), of(.normal, false, hints, test_theme, test_accent, test_alert, true).fg);
    const all: queue.Colors = .{ .bg = 0x6c2525ff, .fg = 0xddddddff, .highlight = 0x0a246aff };
    const c = of(.normal, false, all, test_theme, test_accent, test_alert, true);
    try testing.expectEqual(@as(u32, 0xddddddff), c.fg);
    try testing.expectEqual(@as(u32, 0x0a246aff), c.highlight);
}

test "title_at: the start color at the left, the gradient color at the right" {
    const c = of(.normal, false, .{}, test_theme, test_accent, test_alert, false);
    try testing.expectEqual(@as(u32, 0x008080ff), title_at(c, 0, 416));
    try testing.expectEqual(@as(u32, 0x00ccd8ff), title_at(c, 415, 416));
    try testing.expectEqual(@as(u32, 0x00a6acff), title_at(c, 50, 101));
}

test "theme_of: the theme of the sandbox, light or dark as its windows; the host theme" {
    const both: queue.Sandbox = .{ .name = "code", .color = 0, .gtk_theme = "code-light", .gtk_theme_dark = "code-dark" };
    try testing.expectEqualStrings("code-light", theme_of(both, false).?);
    try testing.expectEqualStrings("code-dark", theme_of(both, true).?);
    // A sandbox that does not follow the color scheme of the host.
    const light: queue.Sandbox = .{ .name = "web", .color = 0, .gtk_theme = "web" };
    try testing.expectEqualStrings("web", theme_of(light, true).?);
    // A sandbox without a theme, and the host: the theme of the host.
    try testing.expectEqual(@as(?[]const u8, null), theme_of(.{ .name = "net", .color = 0 }, true));
    try testing.expectEqual(@as(?[]const u8, null), theme_of(null, false));
}

test "contrast: black on light colors, white on dark colors" {
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xffffffff));
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xc0c0c0ff));
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xd4d0c8ff));
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xffe0a8ff));
    try testing.expectEqual(@as(u32, 0x000000ff), contrast(0xff3333ff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x000000ff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x0a246aff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x6c2525ff));
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x336699ff));
    // Teal: white has 4.8, black 4.4.
    try testing.expectEqual(@as(u32, 0xffffffff), contrast(0x008080ff));
}
