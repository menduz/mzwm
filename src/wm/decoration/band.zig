//! The band between the two sides of a split of a host window (FEATURES.md
//! HW15): an etched line (one pixel of shadow, then one of highlight) with
//! one pixel of the face on each side, 4 px in all, along the height of a
//! horizontal split (the panes side by side) or along the width of a
//! vertical one. A decoration above the window of the host window in the
//! layout holds three solid color strips: split_tree.band_fills gives their
//! places. The pointer on the band is a sizing pointer, and a press on it
//! starts a drag of the ratio of the split (seat.zig, host.zig).

const Self = @This();

const std = @import("std");
const log = std.log.scoped(.band);

const wayland = @import("wayland");
const wl = wayland.client.wl;
const wp = wayland.client.wp;
const river = wayland.client.river;

const split_tree = @import("lib").tabs.split_tree;
const palette = @import("lib").theme.palette;
const utils = @import("../utils.zig");
const Context = @import("../context.zig");
const Window = @import("../window.zig");
const SolidColorComponent = @import("../render/solid_color_component.zig");

const ctx = Context.get();


wl_surface: *wl.Surface,
wp_viewport: *wp.Viewport,
rwm_decoration: *river.DecorationV1,
fills: [3]SolidColorComponent = undefined,

/// The last values that `render` drew; `render` does nothing for the same.
drawn: ?struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    layout: split_tree.Layout,
    bevel: palette.Bevel,
    scale: u32,
} = null,


pub fn init(self: *Self, window: *Window) !void {
    log.debug("<{*}> init for {*}", .{ self, window });

    const wl_surface = try ctx.wl_compositor.createSurface();
    errdefer wl_surface.destroy();

    const wp_viewport = try ctx.wp_viewporter.getViewport(wl_surface);
    errdefer wp_viewport.destroy();

    const rwm_decoration = try window.rwm_window.getDecorationAbove(wl_surface);
    errdefer rwm_decoration.destroy();

    self.* = .{
        .wl_surface = wl_surface,
        .wp_viewport = wp_viewport,
        .rwm_decoration = rwm_decoration,
    };

    var count: usize = 0;
    errdefer for (self.fills[0..count]) |*fill| fill.deinit();
    for (&self.fills) |*fill| {
        try fill.init(wl_surface);
        count += 1;
    }
}


pub fn deinit(self: *Self) void {
    log.debug("<{*}> deinit", .{ self });

    for (&self.fills) |*fill| fill.deinit();
    self.rwm_decoration.destroy();
    self.wp_viewport.destroy();
    self.wl_surface.destroy();
}


/// True when `surface` is the surface of this band or of one of its
/// strips: the pointer is on the band.
pub fn owns(self: *const Self, surface: *const anyopaque) bool {
    if (@as(*const anyopaque, self.wl_surface) == surface) return true;
    for (&self.fills) |*fill| if (@as(*const anyopaque, fill.wl_surface) == surface) return true;
    return false;
}


/// Draw the band of `width` x `height` logical pixels at (`x`, `y`) from
/// the client of the window, with the colors of `bevel`, for an output of
/// `scale` (one unit of the line is one pixel of the output).
pub fn render(self: *Self, x: i32, y: i32, width: i32, height: i32, layout: split_tree.Layout, bevel: palette.Bevel, scale: u32) void {
    if (self.drawn) |d| {
        if (d.x == x and d.y == y and d.width == width and d.height == height and d.layout == layout
            and std.meta.eql(d.bevel, bevel) and d.scale == scale) return;
    }
    self.drawn = .{ .x = x, .y = y, .width = width, .height = height, .layout = layout, .bevel = bevel, .scale = scale };

    log.debug("<{*}> rendering {s} band {}x{} at ({}, {})", .{ self, @tagName(layout), width, height, x, y });

    self.rwm_decoration.setOffset(x, y);
    self.rwm_decoration.syncNextCommit();

    // The decoration itself is transparent. Only the strips have a color.
    const buffer = ctx.wp_single_pixel_buffer_manager.createU32RgbaBuffer(0, 0, 0, 0) catch |err| {
        log.err("<{*}> create buffer failed: {}", .{ self, err });
        return;
    };
    defer buffer.destroy();

    const w = @max(1, width);
    const h = @max(1, height);
    // The strips have logical sizes: the compositor scales them, so the
    // unit of the etched line is one logical pixel at every scale.
    for (split_tree.band_fills(layout, w, h, 1), &self.fills) |f, *fill| {
        fill.render(f.x, f.y, @max(1, f.w), @max(1, f.h), switch (f.part) {
            .face => bevel.face,
            .highlight => bevel.highlight,
            .shadow => bevel.shadow,
        });
    }

    self.wl_surface.attach(buffer, 0, 0);
    self.wl_surface.damage(0, 0, w, h);
    self.wp_viewport.setDestination(w, h);
    self.wl_surface.commit();
}
