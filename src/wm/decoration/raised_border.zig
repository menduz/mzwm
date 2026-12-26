//! The window border style of Windows: a raised outer edge, a raised inner
//! edge, and `face` between the edges and the window. Refer to the "Window
//! Border Style" of the Windows user interface guidelines:
//!
//! - raised outer edge: `face` at the top and left, `frame` at the bottom and
//!   right.
//! - raised inner edge: `highlight` at the top and left, `shadow` at the
//!   bottom and right.
//!
//! A border of 3 pixels or more also has an outline of 1 pixel in `outline`
//! outside the outer edge. The outline shows the focused window.
//!
//! A decoration below the window holds one solid color strip for each line.
//! The strips of the bottom and right lines are above the others, thus they
//! take the corners, as in the frame of Windows. border_strips.zig gives the
//! place of each strip.

const Self = @This();

const std = @import("std");
const log = std.log.scoped(.raised_border);

const wayland = @import("wayland");
const wl = wayland.client.wl;
const wp = wayland.client.wp;
const river = wayland.client.river;

const config = @import("config");

const Context = @import("../context.zig");
const Window = @import("../window.zig");
const SolidColorComponent = @import("../render/solid_color_component.zig");
const border_resize = @import("lib").window.border_resize;
const border_strips = @import("lib").decoration.border_strips;

const ctx = Context.get();

/// The strips, from the bottom of the stack to the top.
const Strip = border_strips.Kind;

const strip_count = border_strips.count;


wl_surface: *wl.Surface,
wp_viewport: *wp.Viewport,
rwm_decoration: *river.DecorationV1,
strips: [strip_count]SolidColorComponent = undefined,

/// The last state that `render` drew. `render` does nothing for the same state.
drawn: ?struct {
    width: i32,
    height: i32,
    border: i32,
    top: i32,
    outline: bool,
    bevel: config.Bevel,
    /// The color of a flat border (`render_flat`). null: the raised border.
    flat: ?u32,
    /// The offset of the window from its place (a host window with panes).
    dx: i32 = 0,
    dy: i32 = 0,
} = null,


pub fn init(self: *Self, window: *Window) !void {
    log.debug("<{*}> init", .{ self });

    const wl_surface = try ctx.wl_compositor.createSurface();
    errdefer wl_surface.destroy();

    const wp_viewport = try ctx.wp_viewporter.getViewport(wl_surface);
    errdefer wp_viewport.destroy();

    const rwm_decoration = try window.rwm_window.getDecorationBelow(wl_surface);
    errdefer rwm_decoration.destroy();

    // The decoration is transparent (`begin`): only the strips show, and
    // only they take the pointer. The frame of a host window with panes goes
    // around the whole place, over the panes of the other windows (HW15):
    // the pointer goes through it to their clients and their rows (HW17).
    const wl_region = try ctx.wl_compositor.createRegion();
    defer wl_region.destroy();
    wl_surface.setInputRegion(wl_region);

    self.* = .{
        .wl_surface = wl_surface,
        .wp_viewport = wp_viewport,
        .rwm_decoration = rwm_decoration,
    };

    // A new subsurface goes above the subsurfaces that the parent has already.
    var count: usize = 0;
    errdefer for (self.strips[0..count]) |*strip| strip.deinit();
    for (&self.strips) |*strip| {
        try strip.init(wl_surface);
        count += 1;
    }
}


pub fn deinit(self: *Self) void {
    log.debug("<{*}> deinit", .{ self });

    for (&self.strips) |*strip| strip.deinit();
    self.rwm_decoration.destroy();
    self.wp_viewport.destroy();
    self.wl_surface.destroy();
}


/// The edges of the border under the pointer at (`x`, `y`) on `surface`.
/// null: `surface` is not a part of this border, or the pointer is not on
/// the border. The pointer is on a strip (the decoration itself takes no
/// input, `init`); the strips fill the border. Refer to border_resize.zig.
pub fn edges_at(self: *const Self, surface: *wl.Surface, x: i32, y: i32) ?border_resize.Edges {
    const d = self.drawn orelse return null;
    // The coordinates on a strip are relative to the strip.
    const px, const py = if (surface == self.wl_surface) .{ x, y } else blk: {
        for (&self.strips) |*strip| {
            if (strip.wl_surface == surface) break :blk .{ x + strip.x, y + strip.y };
        }
        return null;
    };
    return border_resize.edges(px, py, d.width + 2 * d.border, d.height + d.top + 2 * d.border, d.border);
}


/// The decoration for a window of `width` x `height`, with the border and the
/// title bar (`top`), at (`dx`, `dy`) from the place of the window: 0 for
/// a window at its place; the window in the layout of a host window with
/// panes shows in its pane, and the border goes around the host window
/// (HW15). Returns its buffer: the caller destroys it after the commit.
fn begin(self: *Self, width: i32, height: i32, border: i32, top: i32, dx: i32, dy: i32) ?*wl.Buffer {
    const w, const h = border_strips.size(width, height, border, top);

    self.rwm_decoration.setOffset(dx - border, dy - border - top);
    self.rwm_decoration.syncNextCommit();

    // The decoration itself is transparent. Only the strips have a color, so
    // a transparent window does not show a color below it.
    const buffer = ctx.wp_single_pixel_buffer_manager.createU32RgbaBuffer(0, 0, 0, 0) catch |err| {
        log.err("<{*}> create buffer failed: {}", .{ self, err });
        return null;
    };

    self.wl_surface.attach(buffer, 0, 0);
    self.wl_surface.damage(0, 0, w, h);
    self.wp_viewport.setDestination(w, h);
    return buffer;
}


/// Draw the flat border around a window of `width` x `height` and its title
/// bar (`top`): one band of `color`, `border` pixels wide. river draws the
/// flat border around the window only, thus kwm draws it for a window with a
/// title bar.
pub fn render_flat(self: *Self, width: i32, height: i32, border: i32, top: i32, color: u32, dx: i32, dy: i32) void {
    if (self.drawn) |d| {
        if (d.flat == color and d.width == width and d.height == height and d.border == border
            and d.top == top and d.dx == dx and d.dy == dy) return;
    }
    self.drawn = .{ .width = width, .height = height, .border = border, .top = top, .outline = false, .bevel = .{}, .flat = color, .dx = dx, .dy = dy };

    log.debug("<{*}> rendering flat {}x{}, border {}, top {}", .{ self, width, height, border, top });

    const buffer = self.begin(width, height, border, top, dx, dy) orelse return;
    defer buffer.destroy();

    for (&self.strips, 0..) |*strip, i| {
        const kind: Strip = @enumFromInt(i);
        if (border_strips.flat(kind, width, height, border, top, color)) |s| {
            strip.render(s.x, s.y, s.width, s.height, s.color);
        } else {
            // A transparent pixel keeps the strip, without a visible line.
            strip.render(0, 0, 1, 1, 0);
        }
    }

    self.wl_surface.commit();
}


/// Draw the border around a window of `width` x `height`. `border` is the
/// width of the border. `top` is the height of the title bar above the
/// window: the border goes around it too. Without `outline`, the face takes
/// the pixel of the outline.
pub fn render(self: *Self, width: i32, height: i32, border: i32, top: i32, outline: bool, bevel: config.Bevel, dx: i32, dy: i32) void {
    if (self.drawn) |d| {
        if (d.flat == null and d.width == width and d.height == height and d.border == border
            and d.top == top and d.outline == outline and std.meta.eql(d.bevel, bevel) and d.dx == dx and d.dy == dy) return;
    }
    self.drawn = .{ .width = width, .height = height, .border = border, .top = top, .outline = outline, .bevel = bevel, .flat = null, .dx = dx, .dy = dy };

    log.debug("<{*}> rendering {}x{}, border {}, top {}", .{ self, width, height, border, top });

    const buffer = self.begin(width, height, border, top, dx, dy) orelse return;
    defer buffer.destroy();

    // The outline uses the outside pixel. The edges are inside the outline,
    // and the face fills the rest to the window. Refer to border_strips.zig.
    for (&self.strips, 0..) |*strip, i| {
        const kind: Strip = @enumFromInt(i);
        if (border_strips.raised(kind, width, height, border, top, outline, bevel)) |s| {
            strip.render(s.x, s.y, s.width, s.height, s.color);
        } else {
            // A transparent pixel keeps the strip, without a visible line.
            strip.render(0, 0, 1, 1, 0);
        }
    }

    self.wl_surface.commit();
}
