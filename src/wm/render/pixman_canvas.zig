//! The canvas of kwm: a buffer of a surface (render/buffer.zig) with pixman
//! for the fills and fcft for the text, and the icons of icons.zig. The
//! drawing files without Wayland objects (tab_row.zig, title_row.zig) draw
//! on it; the playground (src/playground/canvas.zig) has the same functions
//! on a buffer of pixels in a browser. tab_row.zig lists the functions.

const Self = @This();

const std = @import("std");

const pixman = @import("pixman");

const render_ = @import("../render.zig");
const icons = @import("../icons.zig");
const Bar = @import("../bar.zig");


buffer: *render_.Buffer,
font: *const render_.Font,
/// The clip rectangles, from the first push_clip to the last one; each
/// one is inside the one before.
clips: [4]Rect = undefined,
depth: usize = 0,

const Rect = struct { x: i32, y: i32, width: i32, height: i32 };


/// Fill a rectangle with the color `rgba` (0xRRGGBBAA), over the pixels
/// below it.
pub fn fill(self: *Self, x: i32, y: i32, w: i32, h: i32, rgba: u32) void {
    if (w <= 0 or h <= 0) return;
    const c = render_.utils.color(rgba);
    var rect = [_]pixman.Rectangle16{
        .{ .x = @intCast(x), .y = @intCast(y), .width = @intCast(w), .height = @intCast(h) },
    };
    _ = pixman.Image.fillRectangles(.over, self.buffer.image, &c, 1, &rect);
}


/// Draw `str` with its top at `y` in the color `rgba`. Returns its width.
pub fn text(self: *Self, str: []const u8, x: i32, y: i32, rgba: u32) i32 {
    const c = render_.utils.color(rgba);
    return self.font.render_str(self.buffer, str, &c, x, y);
}


/// The width of `str` in the font of the canvas.
pub fn text_width(self: *Self, str: []const u8) i32 {
    return @intCast(render_.utils.str_width(self.font.font, str) catch 0);
}


pub fn font_height(self: *Self) i32 {
    return self.font.height();
}


/// Draw the icon of the program `app_id` in the square of `size` at (`x`,
/// `y`), in the color `rgba` for a symbolic icon. False: no icon.
pub fn icon(self: *Self, app_id: []const u8, x: i32, y: i32, size: i32, rgba: u32) bool {
    const image = icons.app(app_id, size, rgba) orelse return false;
    Bar.draw_image(self.buffer, image.image, x, y, size);
    return true;
}


/// The next draws stay in the rectangle, and in the clips before it.
pub fn push_clip(self: *Self, x: i32, y: i32, w: i32, h: i32) void {
    var r: Rect = .{ .x = x, .y = y, .width = @max(0, w), .height = @max(0, h) };
    if (self.depth > 0) {
        const outer = self.clips[self.depth - 1];
        const x0 = @max(outer.x, r.x);
        const y0 = @max(outer.y, r.y);
        const x1 = @min(outer.x + outer.width, r.x + r.width);
        const y1 = @min(outer.y + outer.height, r.y + r.height);
        r = .{ .x = x0, .y = y0, .width = @max(0, x1 - x0), .height = @max(0, y1 - y0) };
    }
    if (self.depth == self.clips.len) {
        // Too many clips: the last one takes the place of the one before.
        self.depth -= 1;
    }
    self.clips[self.depth] = r;
    self.depth += 1;
    self.apply();
}


/// The clip of before the last push_clip.
pub fn pop_clip(self: *Self) void {
    if (self.depth == 0) return;
    self.depth -= 1;
    self.apply();
}


fn apply(self: *Self) void {
    const r: Rect = if (self.depth > 0) self.clips[self.depth - 1] else .{ .x = 0, .y = 0, .width = self.buffer.width, .height = self.buffer.height };
    var region: pixman.Region16 = undefined;
    region.initRect(@intCast(r.x), @intCast(r.y), @intCast(r.width), @intCast(r.height));
    defer region.deinit();
    _ = self.buffer.image.setClipRegion(&region);
}
