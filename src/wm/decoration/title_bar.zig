//! The title bar of a window with server side decorations, as the caption of
//! win-classic-theme: the title on the title color (a gradient for the
//! focused window), the icon of the program at the left (as in Windows
//! 2000), and the close button at the right end. A window of a sandbox shows
//! the name of the sandbox before the close button, in the color of the
//! sandbox. A decoration above the window holds the title bar.
//! decoration.zig gives the sizes and the pixels of the close button, and
//! theme.zig the colors.
//!
//! The title bar of a host window (host.zig) is a tab bar: the tag of the
//! sandbox first (or the tag "host" for the windows of the host, HW7), then
//! a tab for each window of the sandbox in the host window, and the close
//! button in the active tab. tab_bar.zig gives the
//! places, and tab_row.zig draws them. With panes, the title bar of the
//! active tab of a pane is the row of that pane, with the tag only in the
//! first row (HW16). title_row.zig draws the title bar of
//! a window on the canvas of pixman_canvas.zig; the playground draws the
//! same with the same files.
//!
//! kwm gets the pointer events of its own surfaces, as for the bar: a press
//! on the close button shows the pressed button, and a release on it closes
//! the window. A press on a tab shows the window of the tab; the seat can
//! then move that window, and a middle click on a tab closes its window
//! (refer to seat.zig and HW24 of FEATURES.md).
//!
//! The title bar uses the font and the scale of the bar of the output.

const Self = @This();

const std = @import("std");
const log = std.log.scoped(.title_bar);

const wayland = @import("wayland");
const wl = wayland.client.wl;
const wp = wayland.client.wp;
const river = wayland.client.river;
const pixman = @import("pixman");

const config = @import("config");

const utils = @import("../utils.zig");
const render_ = @import("../render.zig");
const sandbox = @import("../sandbox.zig");
const decoration = @import("lib").decoration;
const tab_bar = @import("lib").tabs.tab_bar;
const tab_row = @import("lib").tabs.tab_row;
const title_row = @import("lib").decoration.title_row;
const PixmanCanvas = @import("../render/pixman_canvas.zig");
const theme = @import("../theme.zig");
const icons = @import("../icons.zig");
const Context = @import("../context.zig");
const Window = @import("../window.zig");
const Host = @import("../host.zig");
const activity_zig = @import("lib").activity;
const activity_wm = @import("../activity.zig");
const Bar = @import("../bar.zig");

const ctx = Context.get();


/// The sandbox of the window, for the name before the close button, or the
/// tag of a tab bar.
pub const Sandbox = tab_row.Sandbox;

/// The values of a title bar. `render` draws again only for other values.
pub const State = struct {
    /// The width of the window, in logical pixels.
    width: i32,
    focused: bool,
    title: []const u8,
    /// The app_id of the window, for the icon. null: no icon.
    app_id: ?[]const u8,
    /// The name of the sandbox before the close button of a title bar, or
    /// the tag of a tab bar (Window.tab_tag: "host" for a window of the
    /// host). null: no name, no tag.
    sandbox: ?Sandbox,
    colors: theme.TitleColors,
    bevel: config.Bevel,
    /// The host window of the window: the title bar is a tab bar. null: the
    /// title bar of a window.
    host: ?*Host = null,
    /// The pane of the window: the tab bar is the row of that pane (HW16).
    /// null with a host window: its first pane.
    pane: ?*Host.Pane = null,
    /// The row shows the tag of the sandbox: the first row of the host
    /// window (HW16).
    tag: bool = true,
    /// The window is busy: the spinner in place of its icon in a title bar
    /// (AC8). The tabs of a tab bar have their own (Host.tabs_of).
    busy: bool = false,
};


wl_surface: *wl.Surface,
wp_viewport: *wp.Viewport,
rwm_decoration: *river.DecorationV1,
buffers: [2]render_.Buffer = .{ .{}, .{} },

/// The pointer button is down on the close button.
pressed: bool = false,
/// A release on the close button asks to close the window. The next manage
/// sequence closes it.
close_requested: bool = false,
/// A press on a tab: the window of the tab shows in the next manage
/// sequence. Refer to host.zig.
activate_requested: ?*Window = null,
/// The place of the name of the sandbox, in logical pixels of the title bar.
/// The pointer on it shows the tooltip of the sandbox. null: no name.
sandbox_rect: ?decoration.Rect = null,
/// The places of the tabs of a tab bar, in physical pixels.
tabs: tab_row.Layout = .{},
/// What the pointer is on, in a tab bar.
hover: tab_row.Hover = .none,

/// What the last `draw` drew.
drawn: ?struct {
    bar: *Bar,
    scale: u32,
    width: i32,
    focused: bool,
    pressed: bool,
    /// A hash of the title and the name of the sandbox, and of the tabs.
    text: u64,
    sandbox_color: ?u32,
    /// The image of the icon, from the cache of icons.zig.
    icon: ?*pixman.Image,
    colors: theme.TitleColors,
    bevel: config.Bevel,
    hover: tab_row.Hover,
    height: i32,
} = null,
/// The height of the title bar that the offset of the decoration has. 0:
/// not set yet.
offset_height: i32 = 0,


pub fn init(self: *Self, window: *Window) !void {
    log.debug("<{*}> init", .{ self });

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
}


pub fn deinit(self: *Self) void {
    log.debug("<{*}> deinit", .{ self });

    self.rwm_decoration.destroy();
    self.wp_viewport.destroy();
    self.wl_surface.destroy();
    self.buffers[0].deinit();
    self.buffers[1].deinit();
    self.tabs.deinit(ctx.gpa);
}


/// The height of the title bar of `state`: a tab bar is taller.
fn height_of(state: State) i32 {
    return if (state.host != null) tab_bar.height else decoration.height;
}


/// Draw the title bar above the window, if a value changed. Call it in a
/// render sequence.
pub fn render(self: *Self, bar: *Bar, state: State) void {
    const height = height_of(state);
    if (self.offset_height != height) {
        // The title bar is above the window, in the space that the window
        // keeps for it.
        self.rwm_decoration.setOffset(0, -height);
        self.offset_height = height;
    }

    const text = text_hash(state);
    const sandbox_color: ?u32 = if (state.sandbox) |s| s.color else null;
    const icon = find_icon(bar, state);
    if (self.drawn) |d| {
        if (d.bar == bar and d.scale == bar.scale and d.width == state.width
            and d.focused == state.focused and d.pressed == self.pressed and d.text == text
            and std.meta.eql(d.sandbox_color, sandbox_color) and d.icon == icon
            and std.meta.eql(d.colors, state.colors) and std.meta.eql(d.bevel, state.bevel)
            and std.meta.eql(d.hover, self.hover) and d.height == height) return;
    }

    self.draw(bar, state) catch |err| {
        log.err("<{*}> draw failed: {}", .{ self, err });
        return;
    };
    self.drawn = .{
        .bar = bar,
        .scale = bar.scale,
        .width = state.width,
        .focused = state.focused,
        .pressed = self.pressed,
        .text = text,
        .sandbox_color = sandbox_color,
        .icon = icon,
        .colors = state.colors,
        .bevel = state.bevel,
        .hover = self.hover,
        .height = height,
    };
}


/// The icon of the program of the window, at the size of the icon in the
/// caption. null: no icon.
fn find_icon(bar: *const Bar, state: State) ?*pixman.Image {
    if (!ctx.cfg.title_bar_icon) return null;
    const app_id = state.app_id orelse return null;
    const size = utils.logical2physics(i32, decoration.icon_size, bar.scale);
    const icon = icons.app(app_id, size, state.colors.text) orelse return null;
    return icon.image;
}


fn text_hash(state: State) u64 {
    var hasher = std.hash.Wyhash.init(0);
    hasher.update(state.title);
    // The spinner turns and the tabs with activity blink: the phase now
    // when the title bar shows one (AC8, AC9).
    var spins = state.busy and state.host == null;
    var blinks = false;
    if (state.sandbox) |s| {
        hasher.update(&.{ 0 });
        hasher.update(s.name);
    }
    if (state.host) |host| {
        const pane = state.pane orelse host.tree.pane;
        hasher.update(std.mem.asBytes(&pane.tabs.active));
        hasher.update(std.mem.asBytes(&pane.id));
        hasher.update(&.{ if (state.tag) 1 else 0 });
        for (Host.windows_of(pane)) |window| {
            hasher.update(&.{ 0 });
            hasher.update(window.title orelse "");
            hasher.update(&.{ 0 });
            hasher.update(window.app_id orelse "");
            const busy = activity_zig.busy(window.activity);
            hasher.update(&.{ @intFromBool(busy), @intFromBool(window.activity.activity) });
            spins = spins or busy;
            blinks = blinks or window.activity.activity;
        }
    }
    if (spins) hasher.update(std.mem.asBytes(&activity_wm.spinner_frame()));
    if (blinks) hasher.update(&.{ @intFromBool(activity_wm.blink_on()) });
    return hasher.final();
}


fn draw(self: *Self, bar: *Bar, state: State) !void {
    const scale = bar.scale;

    const tabs = state.host != null;
    const w = utils.logical2physics(i32, state.width, scale);
    const h = utils.logical2physics(i32, height_of(state), scale);
    const caption = utils.logical2physics(i32, if (tabs) tab_bar.caption_height else decoration.caption_height, scale);
    if (w <= 0 or h <= 0) return;

    const buffer = self.next_buffer() orelse return error.NoBuffer;
    buffer.init(w, h) catch |err| {
        buffer.busy = false;
        return err;
    };
    var canvas: PixmanCanvas = .{ .buffer = buffer, .font = &bar.font };

    // The caption, and the line below it: the face color for a title bar,
    // the top edge of the page (the highlight) for a tab bar.
    title_row.fill_caption(&canvas, 0, w, caption, state.colors);
    canvas.fill(0, caption, w, h - caption, if (tabs) state.bevel.highlight else state.bevel.face);

    self.sandbox_rect = null;
    if (state.host) |host| {
        try self.draw_tabs(&canvas, scale, state, host, w, caption, h);
    } else if (title_row.draw(&canvas, .{
        .width = w,
        .caption = caption,
        .scale = scale,
        .focused = state.focused,
        .title = state.title,
        .app_id = if (ctx.cfg.title_bar_icon) state.app_id else null,
        .sandbox = state.sandbox,
        .colors = state.colors,
        .bevel = state.bevel,
        .pressed = self.pressed,
        .spinner = if (state.busy) activity_wm.spinner_frame() else null,
    })) |name| {
        self.sandbox_rect = .{
            .x = utils.physics2logical(i32, name.x, scale),
            .y = 0,
            .width = utils.physics2logical(i32, name.width, scale),
            .height = decoration.caption_height,
        };
    }

    self.rwm_decoration.syncNextCommit();
    self.wl_surface.attach(buffer.wl_buffer, 0, 0);
    self.wl_surface.damageBuffer(0, 0, w, h);
    self.wp_viewport.setDestination(state.width, height_of(state));
    self.wl_surface.commit();
}


/// The tab bar of a host window: the tag of the sandbox, the tabs, and the
/// close button of the active tab. Refer to tab_row.zig.
fn draw_tabs(self: *Self, canvas: *PixmanCanvas, scale: u32, state: State, host: *Host, w: i32, caption: i32, h: i32) !void {
    const band_top = utils.logical2physics(i32, tab_bar.tab_top, scale);
    const pane = state.pane orelse host.tree.pane;
    const tabs = try Host.tabs_of(pane, ctx.gpa);
    defer ctx.gpa.free(tabs);
    try tab_row.draw(canvas, ctx.gpa, .{
        .tabs = tabs,
        .active = pane.tabs.active,
        .sandbox = if (state.tag) state.sandbox else null,
        .focused = state.focused,
        .colors = state.colors,
        .bevel = state.bevel,
        .hover = self.hover,
        .pressed = self.pressed,
        .icons = ctx.cfg.title_bar_icon,
        .scale = scale,
        .x0 = 0,
        .x1 = w - utils.logical2physics(i32, decoration.button_margin, scale),
        // The caption (title_row.fill_caption) goes over the whole width.
        .caption_x0 = 0,
        .caption_x1 = w,
        .rows = .{
            .top = band_top - utils.logical2physics(i32, tab_bar.selected_rise, scale),
            .band_top = band_top,
            .edge = caption,
            .bottom = h,
        },
        .spinner_frame = activity_wm.spinner_frame(),
        .blink_on = activity_wm.blink_on(),
    }, &self.tabs);
    // The width of the row, for the tests: the rows of the panes of the top
    // row of a host window add up to its width (HW16).
    log.debug("<{*}> row of pane {} ({s}): {} px wide, {} tabs", .{
        self, pane.id, if (tabs.len > 0) tabs[pane.tabs.active].app_id orelse "" else "", state.width, tabs.len,
    });
    if (self.tabs.tag) |tag| {
        self.sandbox_rect = .{
            .x = utils.physics2logical(i32, tag.x, scale),
            .y = 0,
            .width = utils.physics2logical(i32, tag.width, scale),
            .height = tab_bar.caption_height,
        };
    }
}


fn next_buffer(self: *Self) ?*render_.Buffer {
    for (&self.buffers) |*buffer| {
        if (!buffer.busy) {
            buffer.occupy();
            return buffer;
        }
    }
    return null;
}


fn find(surface: *wl.Surface) ?struct { window: *Window, title_bar: *Self } {
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |window| {
        const title_bar = &(window.title_bar orelse continue);
        if (title_bar.wl_surface == surface) return .{ .window = window, .title_bar = title_bar };
    }
    return null;
}


/// The window whose title bar has the surface `surface`, when `x`, `y` (in
/// logical pixels) is on the name of the sandbox. The pointer there shows
/// the tooltip of the sandbox.
pub fn sandbox_window_at(surface: *wl.Surface, x: i32, y: i32) ?*Window {
    const found = find(surface) orelse return null;
    const rect = found.title_bar.sandbox_rect orelse return null;
    return if (rect.contains(x, y)) found.window else null;
}


/// True when the last draw was a tab bar.
fn is_tabs(self: *const Self) bool {
    const d = self.drawn orelse return false;
    return d.height == tab_bar.height;
}


/// The pointer at (`x`, `y`) in logical pixels, in physical pixels of the
/// buffer.
fn physical(self: *const Self, x: i32, y: i32) struct { x: i32, y: i32 } {
    const scale = if (self.drawn) |d| d.scale else 120;
    return .{ .x = utils.logical2physics(i32, x, scale), .y = utils.logical2physics(i32, y, scale) };
}


/// The tabs at `x`, `y` (in logical pixels) of the tab bar with the surface
/// `surface`: the window of the tab there, or null for the tag or the empty
/// part. null: not a tab bar. The seat gives it to the middle click of
/// tabs.zig (HW24).
pub fn tabs_at(surface: *wl.Surface, x: i32, y: i32) ?Host.TabHit {
    const found = find(surface) orelse return null;
    const self = found.title_bar;
    if (!self.is_tabs()) return null;
    const host = found.window.host orelse return null;
    const pane = host.pane_of(found.window) orelse return null;
    const p = self.physical(x, y);
    const index = self.tabs.tab_at(p.x, p.y) orelse return .{ .tab = null };
    const windows = Host.windows_of(pane);
    return .{ .tab = if (index < windows.len) windows[index] else null };
}


/// The window of the tab at `x`, `y` (in logical pixels) of the tab bar
/// with the surface `surface`. null: not a tab bar, or no tab there. A
/// press on a tab moves that window (refer to seat.zig).
pub fn tab_window_at(surface: *wl.Surface, x: i32, y: i32) ?*Window {
    const hit = tabs_at(surface, x, y) orelse return null;
    return hit.tab;
}


/// The gap of the tabs of a drop at `x` logical pixels from the left end of
/// the title bar. null: not a tab bar.
pub fn drop_index(self: *const Self, x: i32) ?usize {
    if (!self.is_tabs()) return null;
    return self.tabs.drop_index(self.physical(x, 0).x);
}


/// The mark of a drop at the gap `index`, in logical pixels of the title
/// bar. null: not a tab bar.
pub fn drop_mark(self: *const Self, index: usize) ?decoration.Rect {
    if (!self.is_tabs()) return null;
    const scale = self.drawn.?.scale;
    const unit: i32 = @intCast(@max(1, scale / 120));
    const mark = self.tabs.drop_mark(index, unit) orelse return null;
    return .{
        .x = utils.physics2logical(i32, mark.x, scale),
        .y = utils.physics2logical(i32, mark.y, scale),
        .width = @max(1, utils.physics2logical(i32, mark.width, scale)),
        .height = @max(1, utils.physics2logical(i32, mark.height, scale)),
    };
}


/// The pointer is on the close button of the title bar, at (`x`, `y`) in
/// logical pixels.
fn on_close_button(self: *const Self, x: i32, y: i32) bool {
    const d = self.drawn orelse return false;
    if (self.is_tabs()) {
        const close = self.tabs.close orelse return false;
        const p = self.physical(x, y);
        return close.contains(p.x, p.y);
    }
    return decoration.close_button(d.width).contains(x, y);
}


/// A pointer button changed on the surface `surface` of kwm, at `x`, `y` in
/// logical pixels. Returns true when the close button takes the event: a
/// press on it, or the release after that press. A press on a tab shows the
/// window of the tab, and the seat can move it. A press on another part of
/// a title bar can move the window (refer to seat.zig).
pub fn pointer_button(surface: *wl.Surface, x: i32, y: i32, pressed: bool) bool {
    const found = find(surface) orelse return false;
    const self = found.title_bar;
    if (self.drawn == null) return false;
    const on_button = self.on_close_button(x, y);

    if (pressed) {
        if (on_button) {
            if (!self.pressed) {
                self.pressed = true;
                ctx.manage_dirty(@src());
            }
            return true;
        }
        if (tab_window_at(surface, x, y)) |window| {
            if (window != found.window) {
                self.activate_requested = window;
                ctx.manage_dirty(@src());
            }
        }
        return false;
    }
    if (!self.pressed) return false;
    self.pressed = false;
    if (on_button) {
        log.debug("<{*}> close {*}", .{ self, found.window });
        self.close_requested = true;
    }
    ctx.manage_dirty(@src());
    return true;
}


/// The pointer moved on the surface `surface` of kwm, to (`x`, `y`) in
/// logical pixels: the tag, the tab or the close button under it shows the
/// hover.
pub fn pointer_motion(surface: *wl.Surface, x: i32, y: i32) void {
    const found = find(surface) orelse return;
    const self = found.title_bar;
    if (!self.is_tabs()) return;
    const p = self.physical(x, y);
    const hover = self.tabs.hover_at(p.x, p.y);
    if (std.meta.eql(hover, self.hover)) return;
    self.hover = hover;
    ctx.manage_dirty(@src());
}


/// The pointer left the surface `surface` of kwm. A pressed close button
/// comes up, without a close, and the hover goes.
pub fn pointer_leave(surface: *wl.Surface) void {
    const found = find(surface) orelse return;
    const self = found.title_bar;
    var changed = false;
    if (self.pressed) {
        self.pressed = false;
        changed = true;
    }
    if (self.hover != .none) {
        self.hover = .none;
        changed = true;
    }
    if (changed) ctx.manage_dirty(@src());
}
