//! The decorations of a window, without Wayland objects: the negotiation of
//! server side decorations, and the title bar of win-classic-theme (the
//! win98/ submodule of nix-config). window.zig and title_bar.zig give the
//! values of a window to these functions. `zig build test` runs the tests
//! below and those of decoration/.

const std = @import("std");
const testing = std.testing;

/// The drawing of the decorations: the 3D strips of a border, and the row
/// of a title bar.
pub const border_strips = @import("decoration/border_strips.zig");
pub const title_row = @import("decoration/title_row.zig");
pub const spinner = @import("decoration/spinner.zig");


pub const Mode = enum { csd, ssd };


/// The decorations that kwm asks the client to use. kwm always tries server
/// side decorations: only a client without xdg-decoration (for example GTK3)
/// draws its own. A window rule comes first.
pub fn mode(rule: ?Mode, only_supports_csd: bool, default: Mode) Mode {
    if (rule) |m| return m;
    if (only_supports_csd) return .csd;
    return default;
}


/// The height of the title bar, in logical pixels: the caption of Windows
/// (18 pixels), and a line of the face color between it and the window.
pub const caption_height = 18;
pub const height = caption_height + 1;

/// The close button of Windows, in logical pixels, at the right end of the
/// caption.
pub const button_width = 16;
pub const button_height = 14;
/// The space between the button and the right end and the top of the
/// caption.
pub const button_margin = 2;

/// The space at the left of the title.
pub const text_margin = 3;

/// The icon of the program at the left of the caption, as in Windows 2000:
/// 16 logical pixels, `icon_margin` from the left end and from the top.
pub const icon_size = 16;
pub const icon_margin = 1;


/// The start of the title in the caption, in logical pixels: after the icon,
/// when the title bar shows one.
pub fn title_x(icon: bool) i32 {
    return if (icon) icon_margin + icon_size + text_margin else text_margin;
}


pub const Window = struct {
    ssd: bool,
    /// kwm maximizes the window.
    maximized: bool,
    /// The layout gives the window all of the output. The client knows the
    /// window as maximized.
    fills_output: bool,
    fullscreen: bool,
};


/// A window with server side decorations has a title bar, except when it is
/// maximized or fullscreen.
pub fn has_title_bar(window: Window) bool {
    return window.ssd and !window.maximized and !window.fills_output and !window.fullscreen;
}


/// The bar shows the title of the focused window. With
/// `only_without_title_bar`, only when the window has no title bar: the bar
/// then holds the title in place of the title bar.
pub fn bar_shows_title(only_without_title_bar: bool, title_bar: bool) bool {
    return !only_without_title_bar or !title_bar;
}


/// A window that holds the title area of the bar (BR12): a maximized
/// window, or one that fills the output, has no title bar of its own
/// (`has_title_bar`), so the bar shows it also while another window has the
/// focus, for example a floating window above it.
pub fn holds_bar(window: struct { maximized: bool, fills_output: bool }) bool {
    return window.maximized or window.fills_output;
}


/// The window that the title area of the bar shows (BR8, BR12): the first
/// window that holds the bar (`holds(window)`: `holds_bar` of it), else the
/// first window; null without a window. `it.next()` gives the windows on
/// the shown tags of the output as `T`, in the order of the focus: the
/// focused window first, then the one that had the focus before it.
pub fn bar_window(comptime T: type, it: anytype, comptime holds: anytype) ?T {
    var first: ?T = null;
    while (it.next()) |window| {
        if (holds(window)) return window;
        if (first == null) first = window;
    }
    return first;
}


/// A window without a title bar shows the name of its sandbox in a label at
/// its top corner (sandbox_label.zig). A maximized window, or a window that
/// fills the output, has no label while the bar shows its title: the bar
/// shows the name of the sandbox at the right end of the title. When the
/// bar does not show the window (the bar is hidden, or an other window has
/// the focus), the label stays.
pub fn sandbox_name_in_bar(window: struct {
    maximized: bool,
    fills_output: bool,
    /// The bar shows the title of this window.
    bar_shows_window: bool,
}) bool {
    return (window.maximized or window.fills_output) and window.bar_shows_window;
}


/// The space on each side between a tiled window with client side
/// decorations and its place in the layout: `border.csd_margin` of the
/// configuration. With the raised style, the outline of 1 pixel is the outside
/// pixel of the border and the margin (3 pixels or more). A window without
/// the outline takes that pixel: the margin is 1 pixel less.
pub fn csd_margin(margin: i32, border: i32, raised: bool, outline: bool) i32 {
    if (margin <= 0) return 0;
    if (raised and !outline and border + margin >= 3) return margin - 1;
    return margin;
}


/// A press on the title bar of a floating window moves the window, as the
/// pointer_move binding does. A press on the title bar of a tiled window also
/// starts a move, when `tiled_moves` is true: the window becomes floating
/// after a distance (refer to drag.zig). A maximized or fullscreen window does
/// not move. A press on the border resizes the window: refer to
/// border_resize.zig. A press on the decoration out of the border and out of
/// the title bar moves a floating window.
pub fn drag_moves(window: struct {
    floating: bool,
    maximized: bool,
    fullscreen: bool,
    /// The press is on the title bar, not on the border.
    title: bool,
    tiled_moves: bool,
}) bool {
    if (window.maximized or window.fullscreen) return false;
    if (window.floating) return true;
    return window.title and window.tiled_moves;
}


pub const Rect = struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,

    pub fn contains(rect: Rect, x: i32, y: i32) bool {
        return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height;
    }
};


/// The close button in a title bar of `width` logical pixels. The
/// coordinates are relative to the title bar.
pub fn close_button(width: i32) Rect {
    return .{
        .x = width - button_margin - button_width,
        .y = button_margin,
        .width = button_width,
        .height = button_height,
    };
}


/// The place of the name of the sandbox in the caption: at the right, `gap`
/// before the close button at `button_x`. `left` is the start of the title.
/// The title in the bar uses its end as `button_x`, and a `gap` of 0. null:
/// the caption is too narrow for the name. The values are in pixels.
pub fn sandbox_name_x(left: i32, button_x: i32, name_width: i32, gap: i32) ?i32 {
    const x = button_x - gap - name_width;
    return if (x >= left) x else null;
}


/// The color at `x` of a gradient from `start` (at 0) to `end` (at
/// `width - 1`), as Windows paints the caption of the active window. The
/// colors are 0xRRGGBBAA.
pub fn gradient(start: u32, end: u32, x: i32, width: i32) u32 {
    if (width <= 1) return start;
    const pos: i64 = std.math.clamp(x, 0, width - 1);
    const span: i64 = width - 1;
    var result: u32 = 0;
    inline for (.{ 24, 16, 8, 0 }) |shift| {
        const a: i64 = (start >> shift) & 0xff;
        const b: i64 = (end >> shift) & 0xff;
        const c: i64 = a + @divFloor((b - a) * pos + @divFloor(span, 2), span);
        result |= @as(u32, @intCast(c)) << shift;
    }
    return result;
}


/// A pixel of the close button.
pub const Pixel = enum { frame, shadow, face, highlight, glyph };

/// The close button of win-classic-theme: xfwm4/close-active.xpm, without
/// the transparent rows and columns.
///
///     .  frame       +  highlight       @  face
///     #  shadow      o  glyph (the text color of a button)
///
/// The pressed button is the sunken edge of Windows (DrawFrameControl with
/// DFCS_PUSHED): the frame and then the shadow at the top and the left, the
/// highlight at the bottom and the right, and the glyph one pixel down and
/// right. xfwm4/close-pressed.xpm has a different top edge (the shadow, then
/// the face), thus its left edge looks darker than its top edge.
const button_rows = [button_height]*const [button_width]u8{
    "+++++++++++++++.",
    "+@@@@@@@@@@@@@#.",
    "+@@@@@@@@@@@@@#.",
    "+@@@oo@@@@oo@@#.",
    "+@@@@oo@@oo@@@#.",
    "+@@@@@oooo@@@@#.",
    "+@@@@@@oo@@@@@#.",
    "+@@@@@oooo@@@@#.",
    "+@@@@oo@@oo@@@#.",
    "+@@@oo@@@@oo@@#.",
    "+@@@@@@@@@@@@@#.",
    "+@@@@@@@@@@@@@#.",
    "+##############.",
    "................",
};
const pressed_rows = [button_height]*const [button_width]u8{
    "...............+",
    ".#############@+",
    ".#@@@@@@@@@@@@@+",
    ".#@@@@@@@@@@@@@+",
    ".#@@@oo@@@@oo@@+",
    ".#@@@@oo@@oo@@@+",
    ".#@@@@@oooo@@@@+",
    ".#@@@@@@oo@@@@@+",
    ".#@@@@@oooo@@@@+",
    ".#@@@@oo@@oo@@@+",
    ".#@@@oo@@@@oo@@+",
    ".#@@@@@@@@@@@@@+",
    ".#@@@@@@@@@@@@@+",
    "++++++++++++++++",
};


/// The pixel at `x`, `y` of the close button, in logical pixels.
pub fn button_pixel(pressed: bool, x: usize, y: usize) Pixel {
    const rows = if (pressed) &pressed_rows else &button_rows;
    return switch (rows[y][x]) {
        '.' => .frame,
        '#' => .shadow,
        '+' => .highlight,
        'o' => .glyph,
        else => .face,
    };
}


test "mode: kwm always tries server side decorations" {
    // A client with xdg-decoration gets server side decorations, also when it
    // prefers client side decorations.
    try testing.expectEqual(Mode.ssd, mode(null, false, .ssd));
    // The configuration can choose client side decorations.
    try testing.expectEqual(Mode.csd, mode(null, false, .csd));
    // A client without xdg-decoration draws its own.
    try testing.expectEqual(Mode.csd, mode(null, true, .ssd));
    // A window rule comes first.
    try testing.expectEqual(Mode.csd, mode(.csd, false, .ssd));
    try testing.expectEqual(Mode.ssd, mode(.ssd, true, .ssd));
}

test "has_title_bar: a window with server side decorations that is not maximized" {
    const window: Window = .{ .ssd = true, .maximized = false, .fills_output = false, .fullscreen = false };
    try testing.expect(has_title_bar(window));
    var w = window;
    w.ssd = false;
    try testing.expect(!has_title_bar(w));
    w = window;
    w.maximized = true;
    try testing.expect(!has_title_bar(w));
    w = window;
    w.fills_output = true;
    try testing.expect(!has_title_bar(w));
    w = window;
    w.fullscreen = true;
    try testing.expect(!has_title_bar(w));
}

test "close_button: at the right end of the caption" {
    const b = close_button(400);
    try testing.expectEqual(Rect{ .x = 382, .y = 2, .width = 16, .height = 14 }, b);
    try testing.expect(b.contains(382, 2));
    try testing.expect(b.contains(397, 15));
    try testing.expect(!b.contains(398, 8));
    try testing.expect(!b.contains(381, 8));
    try testing.expect(!b.contains(390, 16));
    // The button fits in the caption.
    try testing.expect(b.y + b.height <= caption_height);
}

test "title_x: after the icon" {
    try testing.expectEqual(@as(i32, 3), title_x(false));
    try testing.expectEqual(@as(i32, 20), title_x(true));
    // The icon fits in the caption.
    try testing.expect(icon_margin + icon_size <= caption_height);
}

test "sandbox_name_x: before the close button" {
    const b = close_button(400);
    try testing.expectEqual(@as(?i32, 382 - 2 - 50), sandbox_name_x(text_margin, b.x, 50, 2));
    // The name touches the start of the title.
    try testing.expectEqual(@as(?i32, text_margin), sandbox_name_x(text_margin, 60, 55, 2));
    // A narrow caption has no name.
    try testing.expectEqual(@as(?i32, null), sandbox_name_x(text_margin, 60, 56, 2));
    try testing.expectEqual(@as(?i32, null), sandbox_name_x(text_margin, -4, 10, 2));
}

test "gradient: from the start color to the end color" {
    const start: u32 = 0x000080ff;
    const end: u32 = 0x1084d0ff;
    try testing.expectEqual(start, gradient(start, end, 0, 100));
    try testing.expectEqual(end, gradient(start, end, 99, 100));
    try testing.expectEqual(@as(u32, 0x0842a8ff), gradient(start, end, 50, 101));
    // Out of range and a narrow bar.
    try testing.expectEqual(end, gradient(start, end, 500, 100));
    try testing.expectEqual(start, gradient(start, end, 0, 1));
}

test "button_pixel: each row has the width of the button" {
    for (button_rows, pressed_rows) |row, pressed_row| {
        try testing.expectEqual(@as(usize, button_width), row.len);
        try testing.expectEqual(@as(usize, button_width), pressed_row.len);
    }
}

test "button_pixel: the close button of win-classic-theme" {
    try testing.expectEqual(Pixel.highlight, button_pixel(false, 0, 0));
    try testing.expectEqual(Pixel.frame, button_pixel(false, 15, 0));
    try testing.expectEqual(Pixel.frame, button_pixel(false, 0, 13));
    try testing.expectEqual(Pixel.shadow, button_pixel(false, 14, 5));
    try testing.expectEqual(Pixel.face, button_pixel(false, 1, 1));
    try testing.expectEqual(Pixel.glyph, button_pixel(false, 4, 3));
    // Pressed: the bevel is inverted and the glyph moves one pixel.
    try testing.expectEqual(Pixel.frame, button_pixel(true, 0, 0));
    try testing.expectEqual(Pixel.frame, button_pixel(true, 1, 0));
    try testing.expectEqual(Pixel.shadow, button_pixel(true, 1, 1));
    try testing.expectEqual(Pixel.highlight, button_pixel(true, 15, 0));
    try testing.expectEqual(Pixel.highlight, button_pixel(true, 15, 13));
    try testing.expectEqual(Pixel.highlight, button_pixel(true, 0, 13));
    try testing.expectEqual(Pixel.face, button_pixel(true, 4, 3));
    try testing.expectEqual(Pixel.glyph, button_pixel(true, 5, 4));
}

test "button_pixel: the glyph is the same in both buttons, one pixel apart" {
    for (0..button_height - 1) |y| {
        for (0..button_width - 1) |x| {
            const normal = button_pixel(false, x, y) == .glyph;
            const pressed = button_pixel(true, x + 1, y + 1) == .glyph;
            try testing.expectEqual(normal, pressed);
        }
    }
}

test "button_pixel: the edges of the pressed button are the same at the top and at the left" {
    // The outer line: the frame. The inner line: the shadow.
    for (0..button_height - 1) |i| {
        try testing.expectEqual(button_pixel(true, i, 0), button_pixel(true, 0, i));
        if (i >= 1) try testing.expectEqual(button_pixel(true, i, 1), button_pixel(true, 1, i));
    }
    // The bottom and the right edges are the highlight.
    for (0..button_width) |x| try testing.expectEqual(Pixel.highlight, button_pixel(true, x, button_height - 1));
    for (0..button_height) |y| try testing.expectEqual(Pixel.highlight, button_pixel(true, button_width - 1, y));
}

test "csd_margin: a window without the outline takes the pixel of the outline" {
    // A GTK frame of 4 pixels: a border of 3 pixels and a margin of 2. The
    // outline is the outside pixel.
    try testing.expectEqual(@as(i32, 2), csd_margin(2, 3, true, true));
    // Without the outline, the frame of 4 pixels fills the border of 3
    // pixels and a margin of 1.
    try testing.expectEqual(@as(i32, 1), csd_margin(2, 3, true, false));
}

test "csd_margin: the configuration gives the margin in the other cases" {
    // The flat style has no outline of kwm.
    try testing.expectEqual(@as(i32, 2), csd_margin(2, 3, false, false));
    // Less than 3 pixels: the raised border has no outline.
    try testing.expectEqual(@as(i32, 1), csd_margin(1, 1, true, false));
    // No margin.
    try testing.expectEqual(@as(i32, 0), csd_margin(0, 3, true, false));
    try testing.expectEqual(@as(i32, 0), csd_margin(-1, 3, true, true));
}

test "drag_moves: a floating window by its title bar or its border" {
    try testing.expect(drag_moves(.{ .floating = true, .maximized = false, .fullscreen = false, .title = true, .tiled_moves = true }));
    try testing.expect(drag_moves(.{ .floating = true, .maximized = false, .fullscreen = false, .title = false, .tiled_moves = false }));
    try testing.expect(!drag_moves(.{ .floating = true, .maximized = true, .fullscreen = false, .title = true, .tiled_moves = true }));
    try testing.expect(!drag_moves(.{ .floating = true, .maximized = false, .fullscreen = true, .title = true, .tiled_moves = true }));
}

test "drag_moves: a tiled window only by its title bar" {
    try testing.expect(drag_moves(.{ .floating = false, .maximized = false, .fullscreen = false, .title = true, .tiled_moves = true }));
    try testing.expect(!drag_moves(.{ .floating = false, .maximized = false, .fullscreen = false, .title = false, .tiled_moves = true }));
    try testing.expect(!drag_moves(.{ .floating = false, .maximized = false, .fullscreen = false, .title = true, .tiled_moves = false }));
    try testing.expect(!drag_moves(.{ .floating = false, .maximized = true, .fullscreen = false, .title = true, .tiled_moves = true }));
}

test "sandbox_name_in_bar: a maximized window while the bar shows its title" {
    try testing.expect(sandbox_name_in_bar(.{ .maximized = true, .fills_output = false, .bar_shows_window = true }));
    try testing.expect(sandbox_name_in_bar(.{ .maximized = false, .fills_output = true, .bar_shows_window = true }));
    // The bar does not show the window: the label stays.
    try testing.expect(!sandbox_name_in_bar(.{ .maximized = true, .fills_output = false, .bar_shows_window = false }));
    // A tiled window with client side decorations keeps its label.
    try testing.expect(!sandbox_name_in_bar(.{ .maximized = false, .fills_output = false, .bar_shows_window = true }));
}

test "bar_shows_title: always, or only without a title bar" {
    try testing.expect(bar_shows_title(false, true));
    try testing.expect(bar_shows_title(false, false));
    try testing.expect(!bar_shows_title(true, true));
    try testing.expect(bar_shows_title(true, false));
}

test "holds_bar: a maximized window, or one that fills the output (BR12)" {
    try testing.expect(holds_bar(.{ .maximized = true, .fills_output = false }));
    try testing.expect(holds_bar(.{ .maximized = false, .fills_output = true }));
    try testing.expect(!holds_bar(.{ .maximized = false, .fills_output = false }));
}

test "bar_window: the window that holds the bar, else the focused window (BR12)" {
    // A window of the test: its place in the order of the focus (0: the
    // focused window), and what holds the bar.
    const W = struct {
        focus: u8,
        maximized: bool = false,
        fills_output: bool = false,

        fn holds(w: @This()) bool {
            return holds_bar(.{ .maximized = w.maximized, .fills_output = w.fills_output });
        }
    };
    const Windows = struct {
        items: []const W,
        i: usize = 0,

        fn next(self: *@This()) ?W {
            if (self.i >= self.items.len) return null;
            defer self.i += 1;
            return self.items[self.i];
        }
    };
    // A floating window above a maximized one has the focus: the bar shows
    // the maximized window.
    var it: Windows = .{ .items = &.{ .{ .focus = 0 }, .{ .focus = 1, .maximized = true } } };
    try testing.expectEqual(@as(u8, 1), bar_window(W, &it, W.holds).?.focus);
    // A window that fills the output holds the bar too, behind two others.
    it = .{ .items = &.{ .{ .focus = 0 }, .{ .focus = 1 }, .{ .focus = 2, .fills_output = true } } };
    try testing.expectEqual(@as(u8, 2), bar_window(W, &it, W.holds).?.focus);
    // Of several, the one that had the focus last.
    it = .{ .items = &.{ .{ .focus = 0 }, .{ .focus = 1, .fills_output = true }, .{ .focus = 2, .fills_output = true } } };
    try testing.expectEqual(@as(u8, 1), bar_window(W, &it, W.holds).?.focus);
    // The focused window holds the bar itself.
    it = .{ .items = &.{ .{ .focus = 0, .maximized = true }, .{ .focus = 1, .fills_output = true } } };
    try testing.expectEqual(@as(u8, 0), bar_window(W, &it, W.holds).?.focus);
    // Without one, the focused window (BR8).
    it = .{ .items = &.{ .{ .focus = 0 }, .{ .focus = 1 } } };
    try testing.expectEqual(@as(u8, 0), bar_window(W, &it, W.holds).?.focus);
    // No window.
    it = .{ .items = &.{} };
    try testing.expect(bar_window(W, &it, W.holds) == null);
}


test {
    _ = border_strips;
    _ = title_row;
    _ = spinner;
}
