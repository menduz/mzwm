//! The drawing of the title bar of a window (not a host window), as the
//! caption of win-classic-theme: the title on the title color (a gradient for
//! the focused window), the icon of the program at the left, the name of the
//! sandbox before the close button, and the close button at the right end.
//! title_bar.zig draws it on its buffer (pixman_canvas.zig); the playground
//! (src/playground/) draws it in a browser. decoration.zig gives the sizes
//! and the pixels of the close button, palette.zig the colors. tab_row.zig
//! lists the functions of a canvas. This file has no Wayland objects:
//! `zig build test` runs its tests with a canvas of characters.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;

const decoration = @import("../decoration.zig");
const sandbox = @import("../sandbox.zig");
const palette = @import("../theme/palette.zig");
const tab_row = @import("../tabs/tab_row.zig");
const spinner = @import("spinner.zig");


pub const Sandbox = tab_row.Sandbox;


/// The values of a title bar.
pub const State = struct {
    /// The width of the title bar, and the height of its caption (the rows
    /// above the line below the caption), in physical pixels.
    width: i32,
    caption: i32,
    /// The scale of the output, in 120ths.
    scale: u32,
    focused: bool,
    title: []const u8,
    /// The app_id of the window, for the icon. null: no icon.
    app_id: ?[]const u8,
    sandbox: ?Sandbox,
    colors: palette.TitleColors,
    bevel: palette.Bevel,
    /// The pointer button is down on the close button.
    pressed: bool,
    /// The window is busy: the spinner in place of the icon, with this
    /// bright ball (AC8). null: not busy.
    spinner: ?usize = null,
};


inline fn l2p(v: i32, scale: u32) i32 {
    return @intCast(@divFloor(v * @as(i32, @intCast(scale)), 120));
}


/// The caption from column `from` to the right end of a title bar `width`
/// wide, `caption` rows high: the title color, a gradient from the left end
/// of the title bar.
pub fn fill_caption(canvas: anytype, from: i32, width: i32, caption: i32, colors: palette.TitleColors) void {
    var x = from;
    while (x < width) : (x += 1) {
        canvas.fill(x, 0, 1, caption, decoration.gradient(colors.start, colors.end, x, width));
    }
}


/// Draw the title bar of `state` on `canvas`: the icon, the title, the name
/// of the sandbox and the close button. The caller fills the caption
/// (`fill_caption`) and the line below it. Returns the place of the name of
/// the sandbox, in physical pixels; null: no name.
pub fn draw(canvas: anytype, state: State) ?decoration.Rect {
    const scale = state.scale;
    const w = state.width;
    const caption = state.caption;
    const font_h = canvas.font_height();

    // The close button: the pixels of win-classic-theme, each one a square
    // of whole pixels.
    const p: i32 = @intCast(@max(1, scale / 120));
    const button_w = decoration.button_width * p;
    const button_h = decoration.button_height * p;
    const button_x = w - l2p(decoration.button_margin, scale) - button_w;
    const button_y = @divFloor(caption - button_h, 2);

    // The icon of the program at the left, then the title. The close button
    // covers an icon in a very narrow title bar.
    var icon = false;
    const size = l2p(decoration.icon_size, scale);
    if (state.spinner) |frame| {
        spinner.draw(canvas, l2p(decoration.icon_margin, scale), @divFloor(caption - size, 2), size, frame, state.colors.text);
        icon = true;
    } else if (state.app_id) |app_id| {
        icon = canvas.icon(app_id, l2p(decoration.icon_margin, scale), @divFloor(caption - size, 2), size, state.colors.text);
    }
    const text_y = @divFloor(caption - font_h, 2);
    const text_x = l2p(decoration.title_x(icon), scale);
    if (state.title.len > 0) _ = canvas.text(state.title, text_x, text_y, state.colors.text);

    // The title color again from the space before the button: it covers a
    // long title.
    const gap = 2 * p;
    fill_caption(canvas, @max(0, button_x - gap), w, caption, state.colors);

    // The name of the sandbox at the right, before the close button. The
    // title color covers the title below the name and in the space before
    // the name.
    var name_rect: ?decoration.Rect = null;
    if (state.sandbox) |s| {
        const bg = sandbox.name_color(s.color, state.focused, s.warning);
        const pad = @divFloor(font_h, 3);
        const badge_w = canvas.text_width(s.name) + 2 * pad;
        if (decoration.sandbox_name_x(text_x, button_x, badge_w, gap)) |x| {
            fill_caption(canvas, @max(0, x - pad), w, caption, state.colors);
            canvas.fill(x, @max(0, text_y), badge_w, @min(caption, font_h), bg);
            _ = canvas.text(s.name, x + pad, text_y, sandbox.text_color(bg));
            name_rect = .{ .x = x, .y = 0, .width = badge_w, .height = caption };
        }
    }

    if (button_x >= 0) {
        for (0..decoration.button_height) |by| {
            for (0..decoration.button_width) |bx| {
                const color = switch (decoration.button_pixel(state.pressed, bx, by)) {
                    .frame => state.bevel.frame,
                    .shadow => state.bevel.shadow,
                    .face => state.bevel.face,
                    .highlight => state.bevel.highlight,
                    .glyph => state.colors.button_text,
                };
                canvas.fill(
                    button_x + @as(i32, @intCast(bx)) * p, button_y + @as(i32, @intCast(by)) * p,
                    p, p, color,
                );
            }
        }
    }
    return name_rect;
}


// The tests: a canvas of characters, with a font of 6 x 12 pixels.

const TestCanvas = struct {
    const width = 120;
    const height = 18;
    grid: [height][width]u8 = undefined,
    texts: std.ArrayListUnmanaged(struct { str: []const u8, x: i32 }) = .empty,

    fn init() TestCanvas {
        var c: TestCanvas = .{};
        for (&c.grid) |*row| @memset(row, '.');
        return c;
    }

    fn deinit(self: *TestCanvas) void {
        self.texts.deinit(testing.allocator);
    }

    /// A character for a color: the caption C (any color of the gradient),
    /// the face F, the highlight W, the shadow S, the frame K, the glyph X,
    /// the sandbox T.
    fn char_of(rgba: u32) u8 {
        return switch (rgba) {
            0xc0c0c0ff => 'F',
            0xffffffff => 'W',
            0x808080ff => 'S',
            0x000000ff => 'K',
            0x000000fe => 'X',
            0x008080ff => 'T',
            else => 'C',
        };
    }

    pub fn fill(self: *TestCanvas, x: i32, y: i32, w: i32, h: i32, rgba: u32) void {
        if (w <= 0 or h <= 0) return;
        var row = y;
        while (row < y + h) : (row += 1) {
            var col = x;
            while (col < x + w) : (col += 1) {
                if (col < 0 or row < 0 or col >= width or row >= height) continue;
                self.grid[@intCast(row)][@intCast(col)] = char_of(rgba);
            }
        }
    }

    pub fn text(self: *TestCanvas, str: []const u8, x: i32, _: i32, _: u32) i32 {
        self.texts.append(testing.allocator, .{ .str = str, .x = x }) catch {};
        return self.text_width(str);
    }

    pub fn text_width(_: *TestCanvas, str: []const u8) i32 {
        return 6 * @as(i32, @intCast(str.len));
    }

    pub fn font_height(_: *TestCanvas) i32 {
        return 12;
    }

    pub fn icon(_: *TestCanvas, app_id: []const u8, _: i32, _: i32, _: i32, _: u32) bool {
        return mem.eql(u8, app_id, "with-icon");
    }
};

const test_colors: palette.TitleColors = .{ .start = 0x0a246aff, .end = 0xa6caf0ff, .text = 0xffffffff, .button_text = 0x000000fe };
const test_bevel: palette.Bevel = .{ .face = 0xc0c0c0ff, .highlight = 0xffffffff, .shadow = 0x808080ff, .frame = 0x000000ff, .outline = 0 };

test "draw: the icon, the title, the name of the sandbox and the close button" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    fill_caption(&canvas, 0, TestCanvas.width, TestCanvas.height, test_colors);
    const name = draw(&canvas, .{
        .width = TestCanvas.width,
        .caption = TestCanvas.height,
        .scale = 120,
        .focused = true,
        .title = "htop",
        .app_id = "with-icon",
        .sandbox = .{ .name = "code", .color = 0x008080ff },
        .colors = test_colors,
        .bevel = test_bevel,
        .pressed = false,
    });
    // The title after the icon (1 + 16 + 3), the name before the close
    // button: 24 + 8 of padding, a gap of 2 before the button at 120 - 2 - 16.
    try testing.expectEqualStrings("htop", canvas.texts.items[0].str);
    try testing.expectEqual(@as(i32, 20), canvas.texts.items[0].x);
    try testing.expectEqual(decoration.Rect{ .x = 102 - 2 - 32, .y = 0, .width = 32, .height = 18 }, name.?);
    try testing.expectEqualStrings("code", canvas.texts.items[1].str);
    // The badge is as tall as the text, 3 rows from the top.
    try testing.expectEqual(@as(u8, 'C'), canvas.grid[2][70]);
    try testing.expectEqual(@as(u8, 'T'), canvas.grid[3][70]);
    try testing.expectEqual(@as(u8, 'T'), canvas.grid[14][70]);
    try testing.expectEqual(@as(u8, 'C'), canvas.grid[15][70]);
    // The close button at the right end, 2 from the top: the highlight at
    // its top left, the frame at its bottom right, the glyph inside.
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[2][102]);
    try testing.expectEqual(@as(u8, 'K'), canvas.grid[15][117]);
    try testing.expectEqual(@as(u8, 'X'), canvas.grid[2 + 3][102 + 4]);
    // The caption color between the name and the button.
    try testing.expectEqual(@as(u8, 'C'), canvas.grid[8][101]);
}

test "draw: without an icon the title starts at the text margin; a narrow title bar has no name" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    const name = draw(&canvas, .{
        .width = 40,
        .caption = TestCanvas.height,
        .scale = 120,
        .focused = false,
        .title = "a title that is long",
        .app_id = "no-icon",
        .sandbox = .{ .name = "code", .color = 0x008080ff },
        .colors = test_colors,
        .bevel = test_bevel,
        .pressed = true,
    });
    try testing.expectEqual(@as(i32, 3), canvas.texts.items[0].x);
    try testing.expectEqual(@as(?decoration.Rect, null), name);
    try testing.expectEqual(@as(usize, 1), canvas.texts.items.len);
    // The pressed button (at 40 - 2 - 16): the frame at its top left, the
    // highlight at its bottom right.
    try testing.expectEqual(@as(u8, 'K'), canvas.grid[2][22]);
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[15][37]);
}
