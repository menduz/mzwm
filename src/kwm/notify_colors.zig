//! The colors of a notification, without Wayland objects. notify_view.zig
//! draws with them. Refer to doc/dunst.md, section 1.3.
//!
//! - A notification has the colors of a GTK theme (`Theme`): the theme of
//!   its sandbox, light or dark as the windows of the sandbox
//!   (`theme_of`), or the theme of the host.
//! - The body of a low or a normal notification is a vertical gradient in
//!   the colors of the title bar of the focused window of the theme: the
//!   start color at the top, the gradient color at the bottom (`body_at`).
//! - A critical notification flashes as a widget of the bar with the classes
//!   "blink" and "badge" (widget_class.zig), at the same time: in the phase
//!   on, the body has the color `critical` of `bar.widget_colors`; in the
//!   phase off, it has the gradient of the theme.
//! - After the pointer was on a critical notification once (`seen`), it does
//!   not flash again: the gradient of the theme.
//! - A color of a hint of the client wins over the two phases: one color for
//!   all the body.
//! - The text, the name of the program and the glyph of the close button
//!   have one color: black or white, the one with more contrast on all the
//!   gradient (`contrast_on`).
//! - The close button and the frame (the bezel) have the color of the body
//!   at the middle row of the close button, and its 3D edges (`bezel`).
//! - The buttons of the actions and the progress bar have the window color
//!   of the theme (the face of the 3D objects), and its 3D edges
//!   (`palette`), as win-classic-theme makes its 3D edges from the window
//!   color.
//! - The progress has the accent color of the bar (`bar.widget_colors`),
//!   the color of the media and the sleep widgets.
//!
//! `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

const queue = @import("notify_queue.zig");
const sandbox = @import("sandbox.zig");
const decoration = @import("decoration.zig");


/// The title bar of a theme: a gradient from `start` to `end`.
pub const Title = struct { start: u32, end: u32 };

/// The colors of the GTK theme of a notification (xfwm4/themerc).
pub const Theme = struct {
    /// The window color, the face of the 3D objects (active_color_2).
    face: u32,
    /// The title bar of the focused window (active_color_1,
    /// active_gradient_color).
    title: Title,
};

pub const Colors = struct {
    /// The body: a vertical gradient from `top` to `bottom`. The two are
    /// equal for a body of one color.
    top: u32,
    bottom: u32,
    /// The text, the name of the program, the glyph of the close button and
    /// the timeout bar.
    fg: u32,
    /// The progress.
    highlight: u32,
    /// The buttons of the actions and the progress bar.
    face: u32,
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
    var top = theme.title.start;
    var bottom = theme.title.end;
    if (urgency == .critical and !seen and blink_on) {
        top = alert;
        bottom = alert;
    }
    if (hints.bg) |v| {
        top = v;
        bottom = v;
    }
    return .{
        .top = top,
        .bottom = bottom,
        .fg = hints.fg orelse contrast_on(top, bottom),
        .highlight = hints.highlight orelse accent,
        .face = theme.face,
    };
}


/// The color of the body at the row `row` of a body of `height` rows.
pub fn body_at(colors: Colors, row: i32, height: i32) u32 {
    return decoration.gradient(colors.top, colors.bottom, row, height);
}


/// The 3D edges of the close button and of the frame: the color of the
/// body at `row` (the middle row of the close button) of a body of `height`
/// rows.
pub fn bezel(colors: Colors, row: i32, height: i32) Palette {
    return palette(body_at(colors, row, height));
}


/// The 3D edges of a face color.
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

pub fn palette(bg: u32) Palette {
    return .{
        .face = bg,
        .highlight = edge(bg, 130, 25),
        .shadow = edge(bg, 70, 0),
        .frame = edge(bg, frame_percent, 0),
        .text = contrast(bg),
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
    return contrast_on(color, color);
}

/// Black or white, the one with the larger contrast ratio (WCAG 2) on the
/// two ends `a` and `b` of a gradient: the larger of the two smaller ratios.
/// On equal ratios, white.
pub fn contrast_on(a: u32, b: u32) u32 {
    const la = luminance(a);
    const lb = luminance(b);
    const white = @min(ratio(1, la), ratio(1, lb));
    const black = @min(ratio(la, 0), ratio(lb, 0));
    return if (white >= black) 0xffffffff else 0x000000ff;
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


// The "teal" scheme of win-classic-theme: the face #b5d1d4, the title
// from #008080 to #00ccd8.
const test_theme: Theme = .{
    .face = 0xb5d1d4ff,
    .title = .{ .start = 0x008080ff, .end = 0x00ccd8ff },
};
const test_accent = 0xf29718ff;
const test_alert = 0xff3333ff;

test "a normal notification: the title gradient, the face, the text with contrast" {
    const c = of(.normal, false, .{}, test_theme, test_accent, test_alert, true);
    try testing.expectEqual(Colors{
        .top = 0x008080ff,
        .bottom = 0x00ccd8ff,
        .fg = 0x000000ff,
        .highlight = test_accent,
        .face = 0xb5d1d4ff,
    }, c);
    try testing.expectEqual(c, of(.low, true, .{}, test_theme, test_accent, test_alert, false));
}

test "a critical notification flashes between the alert and the gradient" {
    const on = of(.critical, false, .{}, test_theme, test_accent, test_alert, true);
    try testing.expectEqual(@as(u32, test_alert), on.top);
    try testing.expectEqual(@as(u32, test_alert), on.bottom);
    try testing.expectEqual(@as(u32, 0x000000ff), on.fg);
    try testing.expectEqual(@as(u32, test_accent), on.highlight);
    // The bezel keeps the face of the theme.
    try testing.expectEqual(@as(u32, 0xb5d1d4ff), on.face);
    try testing.expectEqual(of(.normal, false, .{}, test_theme, test_accent, test_alert, true), of(.critical, false, .{}, test_theme, test_accent, test_alert, false));
}

test "a critical notification that the pointer was on: the gradient in the two phases" {
    for ([_]bool{ true, false }) |phase| {
        const c = of(.critical, true, .{}, test_theme, test_accent, test_alert, phase);
        try testing.expectEqual(@as(u32, 0x008080ff), c.top);
        try testing.expectEqual(@as(u32, 0x00ccd8ff), c.bottom);
    }
}

test "a hint of the client wins over the two phases" {
    const hints: queue.Colors = .{ .bg = 0x6c2525ff };
    for ([_]bool{ true, false }) |seen| for ([_]bool{ true, false }) |phase| {
        const c = of(.critical, seen, hints, test_theme, test_accent, test_alert, phase);
        try testing.expectEqual(@as(u32, 0x6c2525ff), c.top);
        try testing.expectEqual(@as(u32, 0x6c2525ff), c.bottom);
    };
    // The text comes from the color of the hint.
    try testing.expectEqual(@as(u32, 0xffffffff), of(.normal, false, hints, test_theme, test_accent, test_alert, true).fg);
    const all: queue.Colors = .{ .bg = 0x6c2525ff, .fg = 0xddddddff, .highlight = 0x0a246aff };
    const c = of(.normal, false, all, test_theme, test_accent, test_alert, true);
    try testing.expectEqual(@as(u32, 0xddddddff), c.fg);
    try testing.expectEqual(@as(u32, 0x0a246aff), c.highlight);
}

test "body_at: the start color at the top, the gradient color at the bottom" {
    const c = of(.normal, false, .{}, test_theme, test_accent, test_alert, false);
    try testing.expectEqual(@as(u32, 0x008080ff), body_at(c, 0, 100));
    try testing.expectEqual(@as(u32, 0x00ccd8ff), body_at(c, 99, 100));
    try testing.expectEqual(@as(u32, 0x00a6acff), body_at(c, 50, 101));
}

test "bezel: the 3D edges of the body at the row of the close button" {
    const c = of(.normal, false, .{}, test_theme, test_accent, test_alert, false);
    try testing.expectEqual(palette(0x008080ff), bezel(c, 0, 100));
    try testing.expectEqual(palette(0x00a6acff), bezel(c, 50, 101));
    // A body of one color (the alert phase): the 3D edges of that color.
    const on = of(.critical, false, .{}, test_theme, test_accent, test_alert, true);
    try testing.expectEqual(palette(test_alert), bezel(on, 7, 60));
    try testing.expectEqual(@as(u32, 0x591111ff), bezel(on, 7, 60).frame);
}

test "contrast_on: the color with more contrast on all the gradient" {
    // Teal: black has 4.4 on #008080 and more on #00ccd8; white has 2.0 on
    // #00ccd8.
    try testing.expectEqual(@as(u32, 0x000000ff), contrast_on(0x008080ff, 0x00ccd8ff));
    // Windows Standard: #0a246a to #a6caf0. White has 1.7 on #a6caf0, black
    // has 1.5 on #0a246a.
    try testing.expectEqual(@as(u32, 0xffffffff), contrast_on(0x0a246aff, 0xa6caf0ff));
    // One color: as contrast.
    try testing.expectEqual(@as(u32, 0xffffffff), contrast_on(0x6c2525ff, 0x6c2525ff));
    try testing.expectEqual(@as(u32, 0x000000ff), contrast_on(0xd4d0c8ff, 0xd4d0c8ff));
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

test "palette: the 3D edges and the text from the background" {
    const p = palette(0x6c2525ff);
    try testing.expectEqual(@as(u32, 0x6c2525ff), p.face);
    try testing.expectEqual(@as(u32, 0xa54949ff), p.highlight);
    try testing.expectEqual(@as(u32, 0x4b1919ff), p.shadow);
    try testing.expectEqual(@as(u32, 0x250c0cff), p.frame);
    try testing.expectEqual(@as(u32, 0xffffffff), p.text);
    const light = palette(0xc0c0c0ff);
    try testing.expectEqual(@as(u32, 0x000000ff), light.text);
    try testing.expectEqual(@as(u32, 0x434343ff), light.frame);
}
