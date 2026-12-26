const Self = @This();

const build_options = @import("build_options");
const std = @import("std");
const mem = std.mem;
const fmt = std.fmt;
const unicode = std.unicode;
const log = std.log.scoped(.bar);

const wayland = @import("wayland");
const wp = wayland.client.wp;
const wl = wayland.client.wl;
const river = wayland.client.river;
const pixman = @import("pixman");
const fcft = @import("fcft");
const mvzr = @import("mvzr");

const utils = @import("utils.zig");
const theme = @import("theme.zig");
const types = @import("types.zig");
const render_ = @import("render.zig");
const sandbox = @import("sandbox.zig");
const decoration = @import("lib").decoration;
const tab_bar = @import("lib").tabs.tab_bar;
const split_tree = @import("lib").tabs.split_tree;
const tab_row = @import("lib").tabs.tab_row;
const PixmanCanvas = @import("render/pixman_canvas.zig");
const Host = @import("host.zig");

/// A row of the panes in the title area (HW20): a pane, its span in physical
/// pixels of the dynamic component, and the places of its tabs.
pub const PaneTabs = struct { pane: *Host.Pane, x0: i32, x1: i32, layout: tab_row.Layout };
const tag_mark = @import("lib").bar.tag_mark;
const tag_menu_zig = @import("lib").bar.tag_menu;
const bar_update = @import("lib").bar.update;
const binding = @import("binding.zig");
const Context = @import("context.zig");
const Seat = @import("seat.zig");
const Output = @import("output.zig");
const Window = @import("window.zig");
const Layout = @import("layout.zig");
const ShellSurface = @import("shell_surface.zig");
const widgets = @import("widgets.zig");
const tooltip = @import("tooltip.zig");
const tray = @import("tray.zig");
const tray_icon = @import("lib").tray.icon;
const gauge = @import("lib").widgets.gauge;
const widget_class = @import("lib").widgets.class;

const ctx = Context.get();
const color_pattern = mvzr.compile("\\^#([0-9a-zA-Z]{8}|!)").?;
pub var status_buffer = @as([256]u8, @splat(0));
/// The menu of the layouts on the tags of all bars. Refer to tag_menu.zig.
var tag_menu: tag_menu_zig.State = .{};

font: render_.Font = undefined,

wl_surface: *wl.Surface = undefined,
shell_surface: ShellSurface = undefined,
wp_viewport: *wp.Viewport = undefined,
wp_fractional_scale: *wp.FractionalScaleV1 = undefined,
static_component: render_.Component = undefined,
dynamic_component: render_.Component = undefined,

output: *Output,

scale: u32,
static_component_damaged: bool = true,
dynamic_component_damaged: bool = true,
background_damaged: bool = true,
hidden: bool,
/// The name of the sandbox in the title area, in physical pixels of the
/// dynamic component, and its window. The pointer on it shows the tooltip of
/// the sandbox. null: no name.
sandbox_cell: ?struct { x0: i32, x1: i32, window: *Window } = null,
/// The rows of the panes of the top row of a host window without title bar
/// in the title area (HW12, HW20): each pane, its span in physical pixels of
/// the dynamic component, and the places of its tabs; and the window of that
/// host window in the layout. Empty: the title area shows a title. Refer to
/// host.zig and tab_row.zig.
pane_tabs: std.ArrayListUnmanaged(PaneTabs) = .empty,
tabs_window: ?*Window = null,

dynamic_splits_buffer: [@typeInfo(types.BarArea).@"enum".field_names.len-2]i32 = undefined,
static_splits: std.ArrayList(i32) = .empty,
dynamic_splits: std.ArrayList(i32) = undefined,

/// The places of the widgets in the dynamic component, in physical pixels.
widget_rects_buffer: [2 * widgets.max_widgets]WidgetRect = undefined,
widget_rects: std.ArrayList(WidgetRect) = undefined,

/// The places of the tray items in the dynamic component, in physical pixels.
tray_rects_buffer: [max_tray_items]TrayRect = undefined,
tray_rects: std.ArrayList(TrayRect) = undefined,

const max_tray_items = 32;

const TrayRect = struct {
    item: *tray.Item,
    /// The area of the item, with half of the spacing at each side.
    x0: i32,
    x1: i32,
    /// The icon.
    icon_x: i32,
    icon_size: i32,
};

const WidgetRect = struct {
    side: widgets.Side,
    index: usize,
    x0: i32,
    x1: i32,
};


pub fn init(self: *Self, output: *Output) !void {
    log.debug("<{*}> init", .{ self });

    const scale = 120;

    self.* = .{
        .output = output,
        .scale = scale,
        .hidden = !ctx.cfg.bar.show_default,
    };

    try self.font.init(ctx.cfg.bar.font, scale);
    errdefer self.font.deinit();

    self.dynamic_splits = .initBuffer(&self.dynamic_splits_buffer);
    self.widget_rects = .initBuffer(&self.widget_rects_buffer);
    self.tray_rects = .initBuffer(&self.tray_rects_buffer);

    if (!self.hidden) {
        try self.show();
    }
}


pub fn deinit(self: *Self) void {
    log.debug("<{*}> deinit", .{ self });

    if (!self.hidden) {
        self.hidden = true;
        self.hide();
    }
    self.font.deinit();

    self.static_splits.deinit(ctx.gpa);
    self.clear_pane_tabs();
    self.pane_tabs.deinit(ctx.gpa);
}


pub inline fn reload_font(self: *Self) void {
    log.debug("<{*}> reload font", .{ self });

    self.font.reload(ctx.cfg.bar.font, self.scale);
}


pub inline fn height(self: *const Self, logical: bool) i32 {
    const min_height = utils.logical2physics(i32, @intCast(ctx.cfg.bar.min_height), self.scale);
    // With the host windows, the bar is as tall as their title bar: the
    // tabs of a host window without title bar have their height in the
    // bar. Refer to tab_bar.zig.
    const tabs_height = if (ctx.cfg.tabs.enabled) utils.logical2physics(i32, tab_bar.height, self.scale) else 0;
    const h = @max(self.font.height(), @max(min_height, tabs_height));
    return if (logical) utils.physics2logical(i32, h, self.scale) else h;
}


/// The top of the text. The text is in the vertical center of the bar.
inline fn text_y(self: *const Self) i16 {
    return @intCast(@divFloor(self.height(false) - self.font.height(), 2));
}


pub fn handle_click(self: *Self, seat: *Seat) void {
    log.debug("<{*}> handle click by {*}", .{ self, seat });

    const pointer_x = seat.pointer_position.x;
    const pointer_y = seat.pointer_position.y;

    // ensure in range
    if (pointer_x < self.output.x or pointer_x > self.output.x + self.output.width) {
        return;
    }
    switch (ctx.cfg.bar.position) {
        .top => {
            if (pointer_y < self.output.y or pointer_y > self.output.y + self.height(true)) {
                return;
            }
        },
        .bottom => {
            if (pointer_y < self.output.y + self.output.height - self.height(true)
                or pointer_y > self.output.y + self.output.height) {
                return;
            }
        }
    }

    var action: ?binding.Action = null;
    defer if (action) |a| {
        seat.append_action(a);
    };

    var x = utils.logical2physics(i32, pointer_x - self.output.x, self.scale);
    if (ctx.cfg.bar.tags) |area| {
        if (x <= self.static_component_width()) {
            for (0.., self.static_splits.items) |i, split| {
                if (x <= split) {
                    const tag = @as(u32, @intCast(1)) << @as(u5, @intCast(i));
                    if (area.layout) {
                        // A click on a selected tag shows the menu of the
                        // layouts. Refer to tag_menu.zig.
                        tag_menu.click(.{ .owner = self, .index = i }, self.output.tag & tag != 0);
                        seat.hover_widget();
                    }
                    // A left or right click on the shown tag only shows the
                    // menu. Refer to tag_menu.zig.
                    const button: tag_menu_zig.Button = switch (seat.button) {
                        .left => .left,
                        .right => .right,
                        else => .other,
                    };
                    if (tag_menu_zig.only_shows_menu(area.layout, button, tag, self.output.tag)) break;
                    const callback_action = area.click.getter.get(seat.button) orelse return;
                    action = switch (callback_action) {
                        .set_window_tag => .{ .set_window_tag = .{ .tag = .{ .tag = tag } } },
                        .toggle_window_tag => .{ .toggle_window_tag = .{ .mask = tag } },
                        .set_output_tag => .{ .set_output_tag = .{ .tag = .{ .tag = tag } } },
                        .toggle_output_tag => .{ .toggle_output_tag = .{ .mask = tag } },
                        else => callback_action,
                    };
                    break;
                }
            }
            return;
        }
    }

    x -= self.static_component_width();
    if (comptime build_options.tray_enabled) {
        if (self.tray_rect_at(x)) |rect| {
            const item = tray.find(rect.item) orelse return;
            const left = utils.physics2logical(i32, self.static_component_width() + rect.icon_x, self.scale);
            const right = utils.physics2logical(i32, self.static_component_width() + rect.icon_x + rect.icon_size, self.scale);
            tray.click(item, seat.button, pointer_x, pointer_y, .{
                .x = left,
                .y = switch (ctx.cfg.bar.position) {
                    .top => self.height(true),
                    .bottom => self.output.height - self.height(true),
                },
                .right = self.output.width - right,
                // Above a bottom bar, the menu ends at the top of the bar.
                .bottom = switch (ctx.cfg.bar.position) {
                    .top => null,
                    .bottom => self.height(true),
                },
            });
            return;
        }
    }
    if (self.widget_index_at(x)) |rect| {
        widgets.click(rect.side, rect.index, seat.button);
        return;
    }
    inline for (0.., &[_]types.BarArea { .mode, .layout, .title }) |i, area_type| {
        if (ctx.cfg.bar.get(area_type)) |area| {
            if (x <= self.dynamic_splits.items[i]) {
                // The tabs of a host window in the title area: a click on a
                // tab shows its window, a click on the close button of the
                // active tab closes it. Refer to host.zig.
                if (area_type == .title and self.tabs_window != null) {
                    const top = switch (ctx.cfg.bar.position) {
                        .top => self.output.y,
                        .bottom => self.output.y + self.output.height - self.height(true),
                    };
                    const y = utils.logical2physics(i32, pointer_y - top, self.scale);
                    // The row of the pane under the pointer (HW20).
                    if (self.pane_tabs_at(x)) |row| {
                        // A middle press on a row waits for its release: the
                        // seat closes the window of the tab at a middle click
                        // (HW24). Refer to seat.zig.
                        if (seat.button == .middle) return;
                        switch (row.layout.hover_at(x, y)) {
                            .tab => |index| {
                                const windows = Host.windows_of(row.pane);
                                if (index < windows.len) {
                                    ctx.focus(windows[index], true);
                                    ctx.manage_dirty(@src());
                                }
                                return;
                            },
                            .close => {
                                // The close button of the active tab of the pane.
                                const windows = Host.windows_of(row.pane);
                                if (row.pane.tabs.active < windows.len) windows[row.pane.tabs.active].close_button();
                                return;
                            },
                            else => {},
                        }
                    }
                }
                action = area.click.getter.get(seat.button) orelse return;
                return;
            }
        }
    }

    if (ctx.cfg.bar.status) |area| {
        if (x > self.dynamic_splits.getLast()) {
            action = area.click.getter.get(seat.button) orelse return;
        }
    }
}


fn widget_index_at(self: *const Self, x: i32) ?WidgetRect {
    for (self.widget_rects.items) |rect| {
        if (x >= rect.x0 and x < rect.x1) return rect;
    }
    return null;
}


fn tray_rect_at(self: *const Self, x: i32) ?TrayRect {
    for (self.tray_rects.items) |rect| {
        if (x >= rect.x0 and x < rect.x1) return rect;
    }
    return null;
}


/// The window whose title the bar shows at `surface_x` of `surface` (the
/// window of the bar, as draw_title): a press there can move the window.
/// null: not the title area, or no title.
pub fn title_window_at(self: *const Self, surface: *wl.Surface, surface_x: i32, surface_y: i32) ?*Window {
    if (self.hidden or surface != self.dynamic_component.wl_surface) return null;
    const area = ctx.cfg.bar.title orelse return null;
    // The splits of the mode, the layout and the title.
    const splits = self.dynamic_splits.items;
    if (splits.len < 3) return null;
    const x = utils.logical2physics(i32, surface_x, self.scale);
    if (x <= splits[1] or x > splits[2]) return null;
    const window = ctx.bar_window_in(self.output) orelse return null;
    if (!decoration.bar_shows_title(area.only_without_title_bar, window.host_title_bar())) return null;
    // The tabs of a host window: a press on a tab moves the window of the
    // tab (the row of the pane under the pointer, HW20).
    if (self.tabs_at(surface, surface_x, surface_y)) |hit| if (hit.tab) |tab| return tab;
    return window;
}


/// The rows of the panes in the title area (HW12, HW20) at (`surface_x`,
/// `surface_y`) of `surface`: the window of the tab there, or null for the
/// tag or the empty part of the row. null: no row there. The seat gives it
/// to the middle click of tabs.zig (HW24).
pub fn tabs_at(self: *const Self, surface: *wl.Surface, surface_x: i32, surface_y: i32) ?Host.TabHit {
    if (self.hidden or surface != self.dynamic_component.wl_surface) return null;
    const window = self.tabs_window orelse return null;
    if (ctx.bar_window_in(self.output) != window) return null;
    const x = utils.logical2physics(i32, surface_x, self.scale);
    const row = self.pane_tabs_at(x) orelse return null;
    const y = utils.logical2physics(i32, surface_y, self.scale);
    const index = row.layout.tab_at(x, y) orelse return .{ .tab = null };
    const windows = Host.windows_of(row.pane);
    return .{ .tab = if (index < windows.len) windows[index] else null };
}


/// True when the title area shows the tag and the tabs of the host window
/// of `window` (HW12, HW20): `window` is a tab of the host window of
/// `tabs_window`. A drag from the title area then moves the host window
/// (HW21). Refer to drag.moves_host.
pub fn shows_tabs_of(self: *const Self, window: *const Window) bool {
    const shown = self.tabs_window orelse return false;
    return shown.host != null and shown.host == window.host;
}


/// The row of a pane in the title area at `x` of the dynamic component
/// (`pane_tabs`). null: no row there.
fn pane_tabs_at(self: *const Self, x: i32) ?*const PaneTabs {
    for (self.pane_tabs.items) |*row| if (x >= row.x0 and x < row.x1) return row;
    return null;
}

fn clear_pane_tabs(self: *Self) void {
    for (self.pane_tabs.items) |*row| row.layout.deinit(ctx.gpa);
    self.pane_tabs.clearRetainingCapacity();
}


/// True when the pointer at `surface_x` on `surface` is on an item of the
/// tray of this bar.
pub fn over_tray(self: *const Self, surface: *wl.Surface, surface_x: i32) bool {
    if (self.hidden or surface != self.dynamic_component.wl_surface) return false;
    return self.tray_rect_at(utils.logical2physics(i32, surface_x, self.scale)) != null;
}


/// The widget, the layout area, the name of a sandbox or the selected tag
/// under a pointer at (`surface_x`, `surface_y`) on `surface`, for the
/// tooltip and for scroll events. `seat` gives the pointer to the tooltip
/// of a sandbox name.
pub fn widget_at(self: *Self, seat: *const Seat, surface: *wl.Surface, surface_x: i32, surface_y: i32) ?tooltip.Target {
    if (self.hidden) return null;
    if (surface == self.static_component.wl_surface) return self.selected_tag_at(surface_x, surface_y);
    if (surface != self.dynamic_component.wl_surface) return null;

    const x = utils.logical2physics(i32, surface_x, self.scale);
    // The layout area is between the first two splits: the end of the mode
    // area and the end of the layout area.
    const area: tooltip.Area, const x0: i32 = blk: {
        if (comptime build_options.tray_enabled) {
            if (self.tray_rect_at(x)) |rect| break :blk .{ .{ .tray = rect.item }, rect.x0 };
        }
        if (self.widget_index_at(x)) |rect| {
            break :blk .{ .{ .widget = .{ .side = rect.side, .index = rect.index } }, rect.x0 };
        }
        const splits = self.dynamic_splits.items;
        if (ctx.cfg.bar.layout != null and splits.len >= 2 and x >= splits[0] and x < splits[1]) {
            break :blk .{ .layout, splits[0] };
        }
        if (self.sandbox_cell) |cell| if (x >= cell.x0 and x < cell.x1) {
            break :blk .{ .{ .sandbox = .{ .window = cell.window, .seat = seat } }, cell.x0 };
        };
        return null;
    };
    const surface_left = self.output.x + utils.physics2logical(i32, self.static_component_width(), self.scale);
    const surface_top = self.output.y + switch (ctx.cfg.bar.position) {
        .top => 0,
        .bottom => self.output.height - self.height(true),
    };
    return .{
        .bar = self,
        .area = area,
        .x = self.output.x + utils.physics2logical(i32, self.static_component_width() + x0, self.scale),
        .pointer_x = surface_left + surface_x,
        .pointer_y = surface_top + surface_y,
    };
}


/// The cell of a tag at `surface_x` of the tags: its index, its left edge
/// in physical pixels, and true when the tag is selected.
const TagCell = struct { index: usize, start: i32, selected: bool };

fn tag_cell_at(self: *const Self, surface_x: i32) ?TagCell {
    const x = utils.logical2physics(i32, surface_x, self.scale);
    var start: i32 = 0;
    for (0.., self.static_splits.items) |i, end| {
        defer start = end;
        if (x >= end) continue;
        if (i >= 32 or x < start) return null;
        const tag = @as(u32, 1) << @as(u5, @intCast(i));
        return .{ .index = i, .start = start, .selected = self.output.tag & tag != 0 };
    }
    return null;
}


/// The pointer is at `surface_x` of `surface`, or on no surface (null).
/// The menu of the layouts shows when the pointer enters a selected tag.
/// Call before `widget_at`. Refer to tag_menu.zig.
pub fn hover_tags(surface: ?*wl.Surface, surface_x: i32) void {
    var it = ctx.outputs.safeIterator(.forward);
    while (it.next()) |output| {
        const bar = &output.bar;
        if (bar.hidden or surface != bar.static_component.wl_surface) continue;
        const cell = bar.tag_cell_at(surface_x) orelse break;
        tag_menu.hover(.{ .owner = bar, .index = cell.index }, cell.selected);
        return;
    }
    tag_menu.hover(null, false);
}


/// The menu of the layouts for a pointer at (`surface_x`, `surface_y`) on
/// the tags. null: the pointer is not on a selected tag, the pointer did not
/// enter the tag while the tag was selected (refer to tag_menu.zig), or
/// `tags.layout` is false.
fn selected_tag_at(self: *Self, surface_x: i32, surface_y: i32) ?tooltip.Target {
    const area = ctx.cfg.bar.tags orelse return null;
    if (!area.layout) return null;
    const cell = self.tag_cell_at(surface_x) orelse return null;
    if (!tag_menu.shows(.{ .owner = self, .index = cell.index }, cell.selected)) return null;
    return .{
        .bar = self,
        .area = .layout,
        .x = self.output.x + utils.physics2logical(i32, cell.start, self.scale),
        .pointer_x = self.output.x + surface_x,
        .pointer_y = self.output.y + surface_y + switch (ctx.cfg.bar.position) {
            .top => 0,
            .bottom => self.output.height - self.height(true),
        },
    };
}


pub fn toggle(self: *Self) void {
    log.debug("<{*}> toggle: {}", .{ self, !self.hidden });

    self.hidden = !self.hidden;
    if (self.hidden) {
        self.hide();
    } else {
        self.show() catch |err| {
            self.hidden = true;
            log.err("<{*}> failed to show: {}", .{ self, err });
            return;
        };
    }
}


pub fn damage(self: *Self, @"type": enum { all, tags, dynamic, layout, mode, title, status }) void {
    log.debug("<{*}> damage {s}", .{ self, @tagName(@"type") });

    // The tooltip of the layout area shows the current layout.
    switch (@"type") {
        .all, .tags, .layout => tooltip.damage(),
        else => {},
    }

    switch (@"type") {
        .all => {
            self.background_damaged = true;
        },
        .tags => {
            self.static_component_damaged = true;
            self.dynamic_component_damaged = true;
        },
        else => self.dynamic_component_damaged = true,
    }
}


/// Draw a change of the status at once, outside of a render sequence.
/// Returns true when the bar needs a render sequence. Refer to
/// bar/update.zig.
pub fn render_status(self: *Self) bool {
    switch (bar_update.when(.{
        .hidden = self.hidden,
        .static = self.static_component_damaged,
        .dynamic = self.dynamic_component_damaged,
        .background = self.background_damaged,
    })) {
        .nothing => return false,
        .render_sequence => return true,
        .now => {
            self.dynamic_component_damaged = false;
            self.render_dynamic_component();
            return false;
        },
    }
}


pub fn render(self: *Self) void {
    if (self.hidden) return;

    log.debug("<{*}> rendering", .{ self });

    if (self.static_component_damaged or self.background_damaged) {
        defer self.static_component_damaged = false;

        self.render_static_component();
    }

    if (self.dynamic_component_damaged or self.background_damaged) {
        defer self.dynamic_component_damaged = false;

        self.render_dynamic_component();
    }

    if (self.background_damaged) {
        defer self.background_damaged = false;

        self.render_background();
    }
}


inline fn static_component_width(self: *Self) i32 {
    return self.static_splits.getLastOrNull() orelse 0;
}


/// The height of a tray icon, in physical pixels: `tray.icon_size`, or the
/// height of the bar. A gauge widget has the same height.
fn icon_size(self: *const Self) i32 {
    const bar_h: i32 = @intCast(self.height(false));
    const cfg = ctx.cfg.bar.tray orelse return bar_h;
    if (cfg.icon_size == 0) return bar_h;
    return @min(bar_h, utils.logical2physics(i32, @intCast(cfg.icon_size), self.scale));
}


inline fn get_pad(self: *const Self) u16 {
    return @intCast(self.font.height());
}


fn render_background(self: *Self) void {
    log.debug("<{*}> rendering background", .{ self });

    const h = self.height(false);
    const logical_h = self.height(true);

    self.shell_surface.sync_next_commit();
    if (comptime build_options.background_enabled) {
        self.shell_surface.place(.{ .above = self.output.background.shell_surface.rwm_shell_surface_node });
    } else {
        self.shell_surface.place(.bottom);
    }
    self.shell_surface.set_position(self.output.x, self.output.y + switch (ctx.cfg.bar.position) {
        .top => 0,
        .bottom => self.output.height - logical_h,
    });

    const buffer = (
        if (ctx.cfg.bar.empty()) blk: {
            const rgba = utils.rgba(theme.bar_base_scheme().normal.bg);
            break :blk ctx.wp_single_pixel_buffer_manager.createU32RgbaBuffer(
                rgba.r,
                rgba.g,
                rgba.b,
                rgba.a
            );
        }
        else ctx.wp_single_pixel_buffer_manager.createU32RgbaBuffer(0, 0, 0, 0)
    ) catch |err| {
        log.err("<{*}> create buffer failed: {}", .{ self, err });
        return;
    };
    defer buffer.destroy();

    self.static_component.manage(0, 0);
    self.dynamic_component.manage(
        utils.physics2logical(i32, self.static_component_width(), self.scale),
        0,
    );

    self.wl_surface.attach(buffer, 0, 0);
    self.wl_surface.damageBuffer(
        0, 0,
        utils.logical2physics(i32, self.output.width, self.scale), h,
    );
    self.wp_viewport.setDestination(self.output.width, logical_h);
    self.wl_surface.commit();
}


fn draw_box(
    self: *const Self,
    buffer: *render_.Buffer,
    inner: bool,
    pos: enum { top, bottom },
    c: *const pixman.Color,
    x: i16,
    y: i16,
) void {
    // The box is at the corner of the text, not of the bar.
    const h: i32 = self.font.height();
    const box_size = self.get_box_size();
    const box_offset: i16 = @intCast(@divFloor(h, 9));
    self.fill_box(
        buffer,
        inner,
        c,
        x + box_offset,
        switch (pos) {
            .top => y + 1,
            .bottom => y + @as(i16, @intCast(h - box_size - 1)),
        },
    );
}


/// The size of a box. The size comes from the font height.
inline fn get_box_size(self: *const Self) u16 {
    return @intCast(@divFloor(self.font.height(), 6) + 2);
}


/// Fill a box with its top-left pixel at (`x`, `y`). If `inner` is true, fill
/// only the inner area, 1 pixel smaller on each side.
fn fill_box(
    self: *const Self,
    buffer: *render_.Buffer,
    inner: bool,
    c: *const pixman.Color,
    x: i16,
    y: i16,
) void {
    const box_size = self.get_box_size();
    var box = [_]pixman.Rectangle16 {
        .{
            .x = x,
            .y = y,
            .width = box_size,
            .height = box_size,
        }
    };
    if (inner) {
        box[0].x += 1;
        box[0].y += 1;
        box[0].width -= 2;
        box[0].height -= 2;
    }
    _ = pixman.Image.fillRectangles(
        .src,
        buffer.image,
        c,
        1,
        &box,
    );
}


fn render_static_component(self: *Self) void {
    log.debug("<{*}> rendering static component", .{ self });

    self.static_splits.clearRetainingCapacity();

    const area = ctx.cfg.bar.tags orelse {
        self.static_splits.append(ctx.gpa, 0) catch |err| {
            log.err("<{*}> append failed: {}", .{ self, err });
        };
        return;
    };

    self.static_splits.ensureTotalCapacity(ctx.gpa, area.tags.len) catch |err| {
        log.err("<{*}> ensure static_splits total capacity to {} failed: {}", .{ self, area.tags.len, err });
        return;
    };

    var texts: std.ArrayList(*const fcft.TextRun) = .empty;
    texts.ensureTotalCapacity(ctx.gpa, area.tags.len) catch |err| {
        log.err("<{*}> initCapacity for texts while render_static_component failed: {}", .{ self, err });
        return;
    };
    defer texts.deinit(ctx.gpa);

    for (area.tags) |label| {
        const utf8 = render_.utils.to_utf8(ctx.gpa, label) catch |err| {
            log.warn("<{*}> to_utf8 failed: {}", .{ self, err });
            return;
        };
        defer ctx.gpa.free(utf8);

        texts.appendBounded(
            self.font.rasterize_text_run(utf8) orelse return
        ) catch unreachable;
    }

    defer {
        for (texts.items) |text| {
            text.destroy();
        }
    }

    const pad = self.get_pad();
    const h: u16 = @intCast(self.height(false));
    const w: u16 = blk: {
        var width: u16 = 0;
        for (texts.items) |text| {
            width += self.tag_cell_width(text, pad, h);
            self.static_splits.appendBounded(@intCast(width)) catch unreachable;
        }
        break :blk width;
    };

    const buffer = self.next_buffer(.static, w, h) orelse return;

    const windows_tag: u32 = self.output.occupied_tags();
    const shape: tag_mark.Shape = if (area.layout)
        layout_shape(self.output, std.meta.activeTag(self.output.current_layout()))
    else .square;

    const scheme = theme.bar_scheme(.tags);
    const select_fg = render_.utils.color(scheme.select.fg);
    const normal_fg = render_.utils.color(scheme.normal.fg);
    const normal_bg = render_.utils.color(scheme.normal.bg);
    const empty_fg = if (theme.bar_empty_fg()) |fg| render_.utils.color(fg) else null;

    const bg_rect = [_]pixman.Rectangle16 {
        .{
            .x = 0,
            .y = 0,
            .width = w,
            .height = h,
        },
    };
    _ = pixman.Image.fillRectangles(.src, buffer.image, &normal_bg, 1, &bg_rect);

    var x: i16 = 0;
    const y = self.text_y();
    for (0.., texts.items) |i, text| {
        const tag: u32 = @as(u32, @intCast(1)) << @as(u5, @intCast(i));

        const tag_width = self.tag_cell_width(text, pad, h);
        defer x += @intCast(tag_width);

        // A selected tag shows a mark in the place of its label: the shape
        // of the layout, or a square.
        if (self.output.tag & tag != 0) {
            self.draw_tag_mark(buffer, &select_fg, shape, x, tag_width, y);
            continue;
        }

        // Only the color of the label tells if the tag has windows.
        const fg = if (empty_fg != null and windows_tag & tag == 0) &empty_fg.?
            else &normal_fg;
        _ = self.font.render_text(
            buffer,
            text,
            fg,
            x+@as(i16, @intCast(@divFloor(tag_width - render_.utils.text_width(text), 2))),
            y,
        );
    }

    self.static_component.render(buffer, self.scale);
}


/// The mark of a selected tag: `shape` in the center of the cell of
/// `cell_width` pixels at `x`. It covers the place of a digit and one
/// logical pixel more on each side. `y` is the top of the text. Refer to
/// tag_mark.zig.
fn draw_tag_mark(
    self: *const Self,
    buffer: *render_.Buffer,
    c: *const pixman.Color,
    shape: tag_mark.Shape,
    x: i16,
    cell_width: u16,
    y: i16,
) void {
    const mark = self.mark_place();
    const side: i32 = @min(mark.side, @as(i32, cell_width));
    const left: i32 = @as(i32, x) + @divFloor(@as(i32, cell_width) - side, 2);
    draw_mark(buffer, c, shape, left, @as(i32, y) + mark.top, side, mark.gap);
}


/// The place of a mark in a line of text of the bar font: the top from the
/// top of the text, the side, and the gap (1 pixel for each scale of 1).
pub fn mark_place(self: *const Self) struct { top: i32, side: i32, gap: i32 } {
    const gap: i32 = @intCast(@max(1, self.scale / 120));
    const mark = tag_mark.place(self.font.height(), self.font.font.ascent, gap);
    return .{ .top = mark.top, .side = mark.side, .gap = gap };
}


/// Draw the mark `shape` of `side` pixels with its top left pixel at
/// (`left`, `top`). Refer to tag_mark.covers.
pub fn draw_mark(
    buffer: *render_.Buffer,
    c: *const pixman.Color,
    shape: tag_mark.Shape,
    left: i32,
    top: i32,
    side: i32,
    gap: i32,
) void {
    var row: i32 = 0;
    while (row < side) : (row += 1) {
        if (top + row < 0) continue;
        // Fill each run of pixels of the row with one rectangle.
        var col: i32 = 0;
        while (col < side) {
            if (!tag_mark.covers(shape, side, gap, col, row)) {
                col += 1;
                continue;
            }
            const start = col;
            while (col < side and tag_mark.covers(shape, side, gap, col, row)) col += 1;
            fill_rect(buffer, .{ .x = left + start, .y = top + row, .width = col - start, .height = 1 }, c);
        }
    }
}


/// The shape of the mark of `layout`, with the settings of the main tag of
/// `output`. The layouts without a shape of their own give a square.
pub fn layout_shape(output: *const Output, layout: Layout.Type) tag_mark.Shape {
    const settings = &output.layouts[@ctz(output.main_tag)];
    return switch (layout) {
        .tile => .{ .tile = side_of(settings.tile.master_location) },
        .deck => .{ .tile = side_of(settings.deck.master_location) },
        .centered_master => .{ .centered = switch (settings.centered_master.direction) {
            inline else => |d| @field(tag_mark.Axis, @tagName(d)),
        } },
        .float => .float,
        .monocle => .maximized,
        .grid, .scroller => .square,
    };
}


fn side_of(location: types.LayoutMasterLocation) tag_mark.Side {
    return switch (location) {
        inline else => |l| @field(tag_mark.Side, @tagName(l)),
    };
}


/// The width of a tag. The tag is a square: the larger of the text width with
/// the pad and the bar height `h`.
inline fn tag_cell_width(_: *const Self, text: *const fcft.TextRun, pad: u16, h: u16) u16 {
    return @max(@as(u16, @intCast(render_.utils.text_width(text)+pad)), h);
}


fn render_dynamic_component(self: *Self) void {
    log.debug("<{*}> rendering dynamic component", .{ self });

    self.dynamic_splits.clearRetainingCapacity();

    const pad = self.get_pad();
    const w: u16 = @intCast(
        utils.logical2physics(i32, self.output.width, self.scale)-self.static_component_width()
    );
    const h: u16 = @intCast(self.height(false));

    const buffer = self.next_buffer(.dynamic, w, h) orelse return;

    var bg_rect = [_]pixman.Rectangle16 {
        .{
            .x = 0,
            .y = 0,
            .width = w,
            .height = h,
        },
    };

    var x: i16 = 0;
    const y = self.text_y();

    if (ctx.cfg.bar.mode) |area| draw_mode: {
        const tag = area.tag(ctx.mode) orelse ctx.mode;
        if (tag.len == 0) break :draw_mode;

        const color = theme.bar_scheme(.{ .mode = ctx.mode }).normal;
        const fg = render_.utils.color(color.fg);
        const bg = render_.utils.color(color.bg);

        _ = pixman.Image.fillRectangles(.src, buffer.image, &bg, 1, &bg_rect);

        x += self.font.render_str(
            buffer,
            tag,
            &fg,
            x+@as(i16, @intCast(@divFloor(pad, 2))),
            y,
        ) + @as(i16, @intCast(pad));
    }
    self.dynamic_splits.appendBounded(x) catch unreachable;

    bg_rect[0].x = x;
    bg_rect[0].width = w - @as(u16, @intCast(x));

    if (ctx.cfg.bar.layout) |area| draw_layout: {
        var layout_tag_buffer: [32]u8 = undefined;
        const layout_tag = blk: {
            const tag = switch (self.output.current_layout()) {
                .tile => |tile| area.tags.tile.getter.get(tile.master_location),
                .grid => |grid| area.tags.grid.getter.get(grid.direction),
                .monocle => area.tags.monocle,
                .deck => |deck| area.tags.deck.getter.get(deck.master_location),
                .scroller => area.tags.scroller,
                .centered_master => |centered_master| area.tags.centered_master.getter.get(centered_master.direction),
                .float => area.tags.float,
            };
            const left = mem.indexOf(u8, tag, "{{") orelse break :blk tag;
            const right = mem.lastIndexOf(u8, tag, "}}") orelse break :blk tag;

            if (left < right) {
                var num: usize = 0;
                var it = ctx.windows.safeIterator(.forward);
                while (it.next()) |window| {
                    if (window.is_visible_in(self.output) and !window.floating) {
                        num += 1;
                    }
                }

                var buf: [8]u8 = undefined;
                const str =
                    if (right-left == 2 or num > 0) fmt.bufPrint(&buf, "{}", .{ num }) catch break :blk tag
                    else tag[left+2..right];

                const n = mem.replace(
                    u8,
                    tag,
                    tag[left..right+2],
                    str,
                    &layout_tag_buffer,
                );
                break :blk layout_tag_buffer[0..tag.len + str.len*n - (right-left+2)*n];
            } else break :blk tag;
        };
        if (layout_tag.len == 0) break :draw_layout;

        const color = theme.bar_scheme(.{ .layout = self.output.current_layout() }).normal;
        const fg = render_.utils.color(color.fg);
        const bg = render_.utils.color(color.bg);

        _ = pixman.Image.fillRectangles(.src, buffer.image, &bg, 1, &bg_rect);

        x += self.font.render_str(
            buffer,
            layout_tag,
            &fg,
            x+@as(i16, @intCast(@divFloor(pad, 2))),
            y,
        ) + @as(i16, @intCast(pad));
    }
    self.dynamic_splits.appendBounded(x) catch unreachable;

    bg_rect[0].x = x;
    bg_rect[0].width = w - @as(u16, @intCast(x));

    // The background of the title area. draw_title draws the title after
    // the widgets.
    const title_start = x;
    {
        const bg = render_.utils.color(
            if (ctx.cfg.bar.title != null) theme.bar_scheme(.title).normal.bg
            else theme.bar_base_scheme().normal.bg
        );
        _ = pixman.Image.fillRectangles(
            .src,
            buffer.image,
            &bg,
            1,
            &bg_rect
        );
    }
    self.dynamic_splits.appendBounded(@intCast(w)) catch unreachable;

    self.widget_rects.clearRetainingCapacity();
    const status_scheme = theme.bar_scheme(.status).normal;
    const status_fg = render_.utils.color(status_scheme.fg);
    const status_bg = render_.utils.color(status_scheme.bg);

    // The end widgets at the right end. `end_x` is where they start.
    var end_x: u16 = w;
    draw_end: {
        var end = self.rasterize_widgets(.end, status_fg) catch |err| {
            log.warn("<{*}> rasterize end widgets failed: {}", .{ self, err });
            break :draw_end;
        };
        defer end.deinit();
        if (end.width == 0) break :draw_end;

        end_x = @intCast(@max(title_start, @as(i16, @intCast(w -| @as(u16, @intCast(end.width)) -| pad))));
        self.draw_widgets(buffer, &end, @intCast(end_x), w, &status_bg, pad, y);
    }

    // The tray at the left of the end widgets. `tray_x` is where it starts.
    var tray_x: u16 = end_x;
    self.tray_rects.clearRetainingCapacity();
    if (comptime build_options.tray_enabled) draw_tray: {
        const cfg = ctx.cfg.bar.tray orelse break :draw_tray;
        const bar_h: i32 = h;
        const size = self.icon_size();
        const symbolic_size = tray_icon.symbolic_size(size, self.scale);
        var item_buffer: [max_tray_items]tray.Shown = undefined;
        const shown = tray.visible_items(&item_buffer, size, symbolic_size, status_scheme.fg, tray.hovered(self));
        if (shown.len == 0) break :draw_tray;

        const gap: i32 = utils.logical2physics(i32, @intCast(cfg.spacing), self.scale);
        const n: i32 = @intCast(shown.len);
        const width: i32 = n * size + (n - 1) * gap + pad;
        tray_x = @intCast(@max(title_start, @as(i32, end_x) - width));

        var rect = [_]pixman.Rectangle16 {
            .{ .x = @intCast(tray_x), .y = 0, .width = end_x - tray_x, .height = h },
        };
        _ = pixman.Image.fillRectangles(.src, buffer.image, &status_bg, 1, &rect);

        var item_x: i32 = @as(i32, tray_x) + @divFloor(pad, 2);
        const item_y: i32 = @divFloor(bar_h - size, 2);
        for (shown) |s| {
            self.draw_tray_item(buffer, s, item_x, item_y, size, symbolic_size, &status_fg);
            self.tray_rects.appendBounded(.{
                .item = s.item,
                .x0 = item_x - @divFloor(gap, 2),
                .x1 = item_x + size + @divFloor(gap + 1, 2),
                .icon_x = item_x,
                .icon_size = size,
            }) catch {};
            item_x += size + gap;
        }
    }

    // The widgets at the left of the tray. `right_x` is where they start.
    var right_x: i16 = @intCast(tray_x);
    draw_right: {
        var right = self.rasterize_widgets(.right, status_fg) catch |err| {
            log.warn("<{*}> rasterize right widgets failed: {}", .{ self, err });
            break :draw_right;
        };
        defer right.deinit();
        if (right.width == 0) break :draw_right;

        right_x = @max(title_start, @as(i16, @intCast(tray_x -| @as(u16, @intCast(right.width)) -| pad)));
        self.draw_widgets(buffer, &right, right_x, tray_x, &status_bg, pad, y);
    }

    // The status text, at the left of the right widgets.
    var status_x = right_x;
    if (ctx.cfg.bar.status) |area| draw_status: {
        const status_text: []const u8 = mem.trimEnd(
            u8,
            switch (area.data) {
                .text => |text| text,
                else => mem.span(@as([*:0]const u8, @ptrCast(&status_buffer))),
            },
            "\n ",
        );
        if (status_text.len == 0) break :draw_status;

        var status = self.rasterize_status(status_text, status_fg) catch |err| {
            log.warn("<{*}> rasterize status failed: {}", .{ self, err });
            break :draw_status;
        };
        defer status.deinit();

        status_x = @max(title_start, right_x -| @as(i16, @intCast(status.width)) -| @as(i16, @intCast(pad)));
        bg_rect[0].x = status_x;
        bg_rect[0].width = @as(u16, @intCast(right_x)) - @as(u16, @intCast(status_x));
        _ = pixman.Image.fillRectangles(.src, buffer.image, &status_bg, 1, &bg_rect);

        x = status_x + @as(i16, @intCast(@divFloor(pad, 2)));
        for (status.runs.items) |item| {
            const cc, const text = item;
            x += self.font.render_text(buffer, text, &cc, x, y);
        }
    }

    // The widgets in the center of the output. They hide the end of a long
    // title, and they move left when the right side needs the space.
    var center_x = status_x;
    draw_center: {
        var center = self.rasterize_widgets(.center, status_fg) catch |err| {
            log.warn("<{*}> rasterize center widgets failed: {}", .{ self, err });
            break :draw_center;
        };
        defer center.deinit();
        if (center.width == 0) break :draw_center;

        const center_w: i32 = @as(i32, @intCast(center.width)) + pad;
        const output_center = @divFloor(utils.logical2physics(i32, self.output.width, self.scale), 2)
            - self.static_component_width();
        var start: i32 = @min(output_center - @divFloor(center_w, 2), @as(i32, status_x) - center_w);
        start = @max(start, title_start);
        center_x = @intCast(start);
        self.draw_widgets(buffer, &center, center_x, @intCast(status_x), &status_bg, pad, y);
    }

    const title_end = @min(center_x, status_x);
    self.dynamic_splits.items[self.dynamic_splits.items.len-1] = title_end;
    self.draw_title(buffer, title_start, title_end);

    self.dynamic_component.render(buffer, self.scale);
}


/// The title of the window of the bar (context.bar_window_in: the maximized
/// window, or the one that fills the output, also without the focus; else
/// the focused window: BR8, BR12), from `start` to `end`. The widgets are
/// at the right of `end`: the title stops there, and the gradient of a
/// caption ends there, as in a title bar.
fn draw_title(self: *Self, buffer: *render_.Buffer, start: i16, end: i16) void {
    self.sandbox_cell = null;
    self.tabs_window = null;
    self.clear_pane_tabs();
    if (end <= start) return;
    const area = ctx.cfg.bar.title orelse return;
    const window = ctx.bar_window_in(self.output) orelse return;
    if (!decoration.bar_shows_title(area.only_without_title_bar, window.host_title_bar())) return;
    log.debug("<{*}> shows <{*}> in the title area", .{ self, window });

    // A host window without title bar (it fills the output, or it is
    // maximized): its tag and its tabs in place of the title; with panes,
    // the rows of the panes of the top row (HW12, HW20).
    if (window.host) |host| if (!window.host_title_bar()) {
        self.draw_tabs(buffer, start, end, window, host);
        return;
    };

    const pad = self.get_pad();
    const h: u16 = @intCast(self.height(false));
    const y = self.text_y();
    const width: u16 = @intCast(end - start);

    // The text of a long title must not go on the widgets.
    var clip: pixman.Region16 = undefined;
    clip.initRect(start, 0, width, h);
    defer clip.deinit();
    _ = buffer.image.setClipRegion(&clip);
    defer {
        var all: pixman.Region16 = undefined;
        all.initRect(0, 0, @intCast(buffer.width), h);
        _ = buffer.image.setClipRegion(&all);
        all.deinit();
    }

    const focused = self.output == ctx.current_output;
    const colors = theme.bar_title(window.title_theme(), focused);
    const fg = render_.utils.color(colors.fg);
    const bg = render_.utils.color(colors.start);
    if (colors.start == colors.end) {
        var rect = [_]pixman.Rectangle16 {
            .{ .x = start, .y = 0, .width = width, .height = h },
        };
        _ = pixman.Image.fillRectangles(.src, buffer.image, &bg, 1, &rect);
    } else {
        var col: i32 = 0;
        while (col < width) : (col += 1) {
            const c = render_.utils.color(decoration.gradient(colors.start, colors.end, col, width));
            var rect = [_]pixman.Rectangle16 {
                .{ .x = @intCast(start + col), .y = 0, .width = 1, .height = h },
            };
            _ = pixman.Image.fillRectangles(.src, buffer.image, &c, 1, &rect);
        }
    }

    // The icon of the program at the left, as on a button of the task bar of
    // Windows 2000. The marks of the window and the title follow it.
    var x = start;
    if (area.icon) draw_icon: {
        const app_id = window.app_id orelse break :draw_icon;
        // 16 logical pixels, as in a title bar: the bitmap of the theme
        // without scaling.
        const size = utils.logical2physics(i32, decoration.icon_size, self.scale);
        const icon = @import("icons.zig").app(app_id, size, colors.fg) orelse break :draw_icon;
        const icon_x: i32 = @as(i32, start) + @divFloor(pad, 2);
        draw_image(buffer, icon.image, icon_x, @divFloor(@as(i32, h) - size, 2), size);
        x = @intCast(icon_x + size);
    }

    if (window.sticky) {
        self.draw_box(buffer, false, .top, &fg, x, y);
    }

    if (window.floating) {
        self.draw_box(
            buffer,
            false,
            if (window.sticky) .bottom else .top,
            &fg,
            x,
            y,
        );

        self.draw_box(
            buffer,
            true,
            if (window.sticky) .bottom else .top,
            &bg,
            x,
            y,
        );
    }

    // The window of a sandbox: the name of the sandbox in the color of the
    // sandbox, at the right end of the title, as before the close button in
    // the title bar. A window on the host shows no name. Refer to
    // sandbox.zig.
    var text_end = end;
    if (window.title_sandbox()) |label| draw_sandbox: {
        const name = label.name;
        const text_w = render_.utils.str_width(self.font.font, name) catch break :draw_sandbox;
        const cell_w: i32 = @intCast(text_w + pad);
        const cell_x: i16 = @intCast(decoration.sandbox_name_x(start, end, cell_w, 0) orelse break :draw_sandbox);
        const color = sandbox.name_color(label.color, focused, label.warning);
        const sandbox_bg = render_.utils.color(color);
        const sandbox_fg = render_.utils.color(sandbox.text_color(color));
        var cell = [_]pixman.Rectangle16 {
            .{ .x = cell_x, .y = 0, .width = @intCast(cell_w), .height = h },
        };
        _ = pixman.Image.fillRectangles(.src, buffer.image, &sandbox_bg, 1, &cell);
        _ = self.font.render_str(
            buffer,
            name,
            &sandbox_fg,
            cell_x+@as(i16, @intCast(@divFloor(pad, 2))),
            y,
        );
        text_end = @max(start, cell_x - @as(i16, @intCast(@divFloor(pad, 2))));
        self.sandbox_cell = .{ .x0 = cell_x, .x1 = cell_x + cell_w, .window = window };
    }

    // A long title stops before the name of the sandbox.
    var title_clip: pixman.Region16 = undefined;
    title_clip.initRect(start, 0, @intCast(text_end - start), h);
    defer title_clip.deinit();
    _ = buffer.image.setClipRegion(&title_clip);

    _ = self.font.render_str(
        buffer,
        window.title orelse "???",
        &fg,
        x+@as(i16, @intCast(@divFloor(pad, 2))),
        y,
    );
}


/// The title area of the bar for a host window without title bar, from
/// `start` to `end`: the rows of the panes of the top row of the host
/// window (HW12, HW20), each over a share of the area in the proportion of
/// the width of its pane (split_tree.bar_spans), the band between two rows
/// as the band between the panes; a row is the caption of the title bar of
/// its pane (the active colors for the focused pane) with the tag of the
/// sandbox in the first row and the tabs, and the top edge of the page in
/// the last row. The tabs are as in the title bar of a host window (the bar
/// is as tall). Refer to tab_row.zig.
fn draw_tabs(self: *Self, buffer: *render_.Buffer, start: i16, end: i16, window: *Window, host: *Host) void {
    const h: i32 = self.height(false);
    const unit: i32 = @intCast(@max(1, self.scale / 120));
    const focused = self.output == ctx.current_output;
    const theme_name = window.title_theme();
    var bevel = theme.bevel_of(theme_name, true);
    bevel.outline = 0;
    var canvas: PixmanCanvas = .{ .buffer = buffer, .font = &self.font };

    // The panes of the top row in their order, with the widths of their
    // places; a host window of one pane: that pane.
    var panes: std.ArrayListUnmanaged(*Host.Pane) = .empty;
    defer panes.deinit(ctx.gpa);
    var widths: std.ArrayListUnmanaged(i32) = .empty;
    defer widths.deinit(ctx.gpa);
    const place = host.place() orelse return;
    if (host.tree.* == .pane) {
        panes.append(ctx.gpa, host.tree.pane) catch return;
        widths.append(ctx.gpa, place.w) catch return;
    } else for (host.slots.items) |slot| {
        if (!split_tree.top_row(slot.rect, place)) continue;
        panes.append(ctx.gpa, slot.pane) catch return;
        widths.append(ctx.gpa, slot.rect.w) catch return;
    }
    if (panes.items.len == 0) return;
    const spans = ctx.gpa.alloc(split_tree.Span, panes.items.len) catch return;
    defer ctx.gpa.free(spans);
    const gap = utils.logical2physics(i32, split_tree.split_width, self.scale);
    split_tree.bar_spans(widths.items, spans, start, end, gap);

    const band_top = @max(0, h - unit - utils.logical2physics(i32, decoration.caption_height, self.scale));
    for (panes.items, spans, 0..) |pane, span, i| {
        const width = span.x1 - span.x0;
        if (width <= 0) continue;
        if (i > 0) {
            for (split_tree.band_fills(.horizontal, gap, h, unit)) |f| {
                canvas.fill(span.x0 - gap + f.x, f.y, f.w, f.h, switch (f.part) {
                    .face => bevel.face,
                    .shadow => bevel.shadow,
                    .highlight => bevel.highlight,
                });
            }
        }
        const active_row = focused and host.focused == pane;
        const colors = theme.title_colors_of(theme_name, active_row);
        var col: i32 = 0;
        while (col < width) : (col += 1) canvas.fill(span.x0 + col, 0, 1, h, decoration.gradient(colors.start, colors.end, col, width));
        canvas.fill(span.x0, h - unit, width, unit, bevel.highlight);
        const tabs = Host.tabs_of(pane, ctx.gpa) catch |err| {
            log.err("<{*}> draw tabs failed: {}", .{ self, err });
            return;
        };
        defer ctx.gpa.free(tabs);
        var layout: tab_row.Layout = .{};
        tab_row.draw(&canvas, ctx.gpa, .{
            .tabs = tabs,
            .active = pane.tabs.active,
            .sandbox = if (i == 0) window.title_sandbox() else null,
            .focused = active_row,
            .colors = colors,
            .bevel = bevel,
            .hover = .none,
            .pressed = false,
            .icons = ctx.cfg.title_bar_icon,
            .scale = self.scale,
            .x0 = span.x0,
            .x1 = span.x1,
            .caption_x0 = span.x0,
            .caption_x1 = span.x1,
            .rows = .{
                .top = @max(0, band_top - utils.logical2physics(i32, tab_bar.selected_rise, self.scale)),
                .band_top = band_top,
                .edge = h - unit,
                .bottom = h,
            },
        }, &layout) catch |err| {
            log.err("<{*}> draw tabs failed: {}", .{ self, err });
            layout.deinit(ctx.gpa);
            return;
        };
        if (i == 0) if (layout.tag) |tag| {
            self.sandbox_cell = .{ .x0 = tag.x, .x1 = tag.x + tag.width, .window = window };
        };
        self.pane_tabs.append(ctx.gpa, .{ .pane = pane, .x0 = span.x0, .x1 = span.x1, .layout = layout }) catch {
            layout.deinit(ctx.gpa);
            return;
        };
        // The span in the dynamic component, then the width of the static
        // component (the tags) before it, in physical pixels: a test adds
        // the two to press on the row.
        log.debug("<{*}> tabs of pane {} of {*} in the bar, {} to {}, after {} of the tags", .{ self, pane.id, host, span.x0, span.x1, self.static_component_width() });
    }
    self.tabs_window = window;
}


/// Draw a tray item in the square of `size` at (`x`, `y`): its icon, or the
/// first letter of its name. A symbolic icon is `symbolic_size`, in the
/// middle of the square. `fg` is the color of the text.
fn draw_tray_item(
    self: *Self,
    buffer: *render_.Buffer,
    shown: tray.Shown,
    x: i32,
    y: i32,
    size: i32,
    symbolic_size: i32,
    fg: *const pixman.Color,
) void {
    if (shown.icon) |icon| {
        const side = if (icon.symbolic) symbolic_size else size;
        const offset = tray_icon.offset(size, side);
        draw_image(buffer, icon.image, x + offset, y + offset, side);
        return;
    }
    const utf32 = render_.utils.to_utf8(ctx.gpa, shown.item.letter()) catch return;
    defer ctx.gpa.free(utf32);
    const run = self.font.rasterize_text_run(utf32) orelse return;
    defer run.destroy();
    const text_w: i32 = @intCast(render_.utils.text_width(run));
    _ = self.font.render_text(buffer, run, fg, x + @divFloor(size - text_w, 2), self.text_y());
}


/// Draw `image` in the square of `size` at (`x`, `y`), with its aspect ratio.
pub fn draw_image(buffer: *render_.Buffer, image: *pixman.Image, x: i32, y: i32, size: i32) void {
    const image_w = image.getWidth();
    const image_h = image.getHeight();
    const side = @max(image_w, image_h);
    if (side <= 0 or size <= 0) return;
    const w = @divFloor(image_w * size, side);
    const h = @divFloor(image_h * size, side);

    var transform: pixman.Transform = undefined;
    const ratio: pixman.Fixed = @enumFromInt(@divFloor(side * 65536, size));
    pixman.Transform.initScale(&transform, ratio, ratio);
    _ = image.setTransform(&transform);
    // Pixel art stays sharp when the size is a multiple.
    const filter: pixman.Filter =
        if (@mod(size, side) == 0) .nearest
        else if (side > size) .best
        else .good;
    var no_params = [_]pixman.Fixed { @enumFromInt(0) };
    _ = image.setFilter(filter, &no_params, 0);

    pixman.Image.composite32(
        .over, image, null, buffer.image,
        0, 0, 0, 0,
        x + @divFloor(size - w, 2), y + @divFloor(size - h, 2), w, h,
    );
}


const StatusText = struct {
    runs: std.ArrayList(struct { pixman.Color, *const fcft.TextRun }) = .empty,
    width: u32 = 0,

    fn deinit(self: *StatusText) void {
        for (self.runs.items) |item| {
            item[1].destroy();
        }
        self.runs.deinit(ctx.gpa);
    }
};


/// Rasterize a status text. `^#RRGGBBAA` changes the color of the text that
/// follows, and `^#!` sets the default color again.
fn rasterize_status(self: *Self, status_text: []const u8, fg: pixman.Color) !StatusText {
    var result: StatusText = .{};
    errdefer result.deinit();

    var i: usize = 0;
    var c = fg;
    var it = color_pattern.iterator(status_text);
    var match = it.next();
    while (i < status_text.len) {
        if (match == null or i < match.?.start) {
            const end = if (match) |m| m.start else status_text.len;
            defer i = end;

            const utf8 = try render_.utils.to_utf8(ctx.gpa, status_text[i..end]);
            defer ctx.gpa.free(utf8);

            const text = self.font.rasterize_text_run(utf8) orelse return error.RasterizeFailed;
            result.runs.append(ctx.gpa, .{ c, text }) catch |err| {
                text.destroy();
                return err;
            };
        } else if (i == match.?.start) blk: {
            defer {
                i += match.?.slice.len;
                match = it.next();
            }

            if (match.?.slice.len == 3) {
                c = fg;
            } else {
                const hex = match.?.slice[2..];
                c = render_.utils.color(fmt.parseInt(u32, hex, 16) catch |err| {
                    log.err("parseInt failed: {}", .{ err });
                    break :blk;
                });
            }
        } else unreachable;
    }

    for (result.runs.items) |item| {
        _, const text = item;
        result.width += render_.utils.text_width(text);
    }
    return result;
}


/// The rasterized widgets of one side, with the space between them.
/// A gauge widget in a row: its bars and its colors. Refer to gauge.zig.
const GaugeDraw = struct {
    levels: gauge.Levels,
    bar_width: i32,
    height: i32,
    /// The color of the text: the fill at 80%, and the border at 35% on
    /// `bg`.
    fg: u32,
    bg: u32,
};

/// A symbolic icon of a widget in a row, in a square of `size` (the size of
/// a tray icon). Refer to tray/icon.zig.
const IconDraw = struct {
    image: *pixman.Image,
    symbolic: bool,
    size: i32,
    symbolic_size: i32,
};

const WidgetRow = struct {
    side: widgets.Side,
    texts: std.ArrayList(struct {
        index: usize,
        text: StatusText,
        gauge: ?GaugeDraw = null,
        icon: ?IconDraw = null,
        /// The fill of a badge, or null.
        fill: ?pixman.Color = null,
        /// Pixels between the edge of a badge and its text, also without
        /// the fill.
        badge_pad: u32 = 0,
    }) = .empty,
    gap: u32 = 0,
    width: u32 = 0,

    fn deinit(self: *WidgetRow) void {
        for (self.texts.items) |*item| item.text.deinit();
        self.texts.deinit(ctx.gpa);
    }
};


fn rasterize_widgets(self: *Self, side: widgets.Side, fg: pixman.Color) !WidgetRow {
    var row: WidgetRow = .{ .side = side, .gap = @intCast(self.get_pad()) };
    errdefer row.deinit();

    var glyph: ?i32 = null;
    for (0.., widgets.states(side)) |index, state| {
        if (state.hidden) continue;
        if (state.gauge.bars_len > 0) {
            const bar_width = glyph orelse self.glyph_width();
            glyph = bar_width;
            const g: GaugeDraw = .{
                .levels = state.gauge,
                .bar_width = bar_width,
                .height = self.icon_size(),
                .fg = theme.bar_scheme(.status).normal.fg,
                .bg = theme.bar_scheme(.status).normal.bg,
            };
            if (row.texts.items.len > 0) row.width += row.gap;
            const text: StatusText = .{ .width = @intCast(gauge.width(&state.gauge, bar_width)) };
            row.width += text.width;
            try row.texts.append(ctx.gpa, .{ .index = index, .text = text, .gauge = g });
            continue;
        }
        const badge = widgets.badge(&state);
        const icon = self.widget_icon(&state, badge);
        if (state.text.items.len == 0 and icon == null) continue;

        const text_fg = if (badge) |b| render_.utils.color(b.text) else fg;
        var text: StatusText = if (state.text.items.len > 0)
            try self.rasterize_status(widgets.text(&state), text_fg)
        else .{ .width = 0 };
        errdefer text.deinit();
        if (row.texts.items.len > 0) row.width += row.gap;
        row.width += text.width;
        if (icon) |i| {
            row.width += @intCast(i.size);
            // A space of half a gap between the icon and the text.
            if (text.width > 0) row.width += row.gap / 2;
        }
        // A badge has a quarter of a gap at each side, also in the off
        // phase of the flashing, so that the widgets do not move.
        const badge_pad = if (state.badge != null) row.gap / 4 else 0;
        row.width += 2 * badge_pad;
        try row.texts.append(ctx.gpa, .{
            .index = index,
            .text = text,
            .icon = icon,
            .fill = if (badge) |b| render_.utils.color(b.fill) else null,
            .badge_pad = badge_pad,
        });
    }
    return row;
}


/// The symbolic icon of a widget, in the color of its class, or in the
/// color of the bar text. The icon of a badge is in the color of the text
/// of the badge. null: no icon, or no file for its name.
fn widget_icon(self: *Self, state: *const widgets.State, badge: ?widget_class.Badge) ?IconDraw {
    if (comptime !build_options.tray_enabled) return null;
    if (state.icon.items.len == 0) return null;
    const size = self.icon_size();
    const symbolic_size = tray_icon.symbolic_size(size, self.scale);
    const color = if (badge) |b| b.text else state.icon_color orelse theme.bar_scheme(.status).normal.fg;
    const icon = @import("icons.zig").get(state.icon.items, "", size, symbolic_size, color) orelse return null;
    return .{ .image = icon.image, .symbolic = icon.symbolic, .size = size, .symbolic_size = symbolic_size };
}


/// Fill the background from `x0` to `x1`, and draw the widgets from `x0`.
fn draw_widgets(
    self: *Self,
    buffer: *render_.Buffer,
    row: *const WidgetRow,
    x0: i16,
    x1: u16,
    bg: *const pixman.Color,
    pad: u16,
    y: i16,
) void {
    var rect = [_]pixman.Rectangle16 {
        .{
            .x = x0,
            .y = 0,
            .width = x1 -| @as(u16, @intCast(x0)),
            .height = @intCast(self.height(false)),
        },
    };
    _ = pixman.Image.fillRectangles(.src, buffer.image, bg, 1, &rect);

    const half_gap: i32 = @intCast(row.gap / 2);
    var x: i32 = x0 + @as(i32, @intCast(@divFloor(pad, 2)));
    for (row.texts.items) |item| {
        const start = x;
        if (item.fill) |*fill| {
            const width = item.text.width + 2 * item.badge_pad + if (item.icon) |icon|
                @as(u32, @intCast(icon.size)) + if (item.text.width > 0) row.gap / 2 else 0
            else 0;
            fill_rect(buffer, .{ .x = x, .y = 0, .width = @intCast(width), .height = @intCast(self.height(false)) }, fill);
        }
        x += @intCast(item.badge_pad);
        if (item.gauge) |g| {
            draw_gauge(buffer, &g, x, @divFloor(@as(i32, @intCast(self.height(false))) - g.height, 2), bg);
            x += @intCast(item.text.width);
        }
        if (item.icon) |icon| {
            const side = if (icon.symbolic) icon.symbolic_size else icon.size;
            const offset = tray_icon.offset(icon.size, side);
            const top = @divFloor(@as(i32, @intCast(self.height(false))) - icon.size, 2);
            draw_image(buffer, icon.image, x + offset, top + offset, side);
            x += icon.size;
            if (item.text.width > 0) x += @intCast(row.gap / 2);
        }
        for (item.text.runs.items) |run| {
            const cc, const text = run;
            x += self.font.render_text(buffer, text, &cc, x, y);
        }
        x += @intCast(item.badge_pad);
        self.widget_rects.appendBounded(.{
            .side = row.side,
            .index = item.index,
            .x0 = start - half_gap,
            .x1 = x + half_gap,
        }) catch {};
        x += @intCast(row.gap);
    }
}

/// The width of a glyph of the bar font, in physical pixels: the advance
/// of "0".
fn glyph_width(self: *Self) i32 {
    const utf32 = render_.utils.to_utf8(ctx.gpa, "0") catch return 1;
    defer ctx.gpa.free(utf32);
    const run = self.font.rasterize_text_run(utf32) orelse return 1;
    defer run.destroy();
    return @max(1, @as(i32, @intCast(render_.utils.text_width(run))));
}


/// Draw a gauge at `x`, with its top at `y`: the border in the inactive
/// color of the symbolic icons, the inside of each bar in `bg`, and the
/// fill of each column. Refer to gauge.zig.
fn draw_gauge(buffer: *render_.Buffer, g: *const GaugeDraw, x: i32, y: i32, bg: *const pixman.Color) void {
    const l = gauge.layout(&g.levels, x, y, g.bar_width, g.height);
    fill_rect(buffer, l.box, &render_.utils.color(gauge.border_color(g.fg, g.bg)));
    for (l.insides[0..g.levels.bars_len]) |inside| fill_rect(buffer, inside, bg);
    for (g.levels.slice(), 0..) |level, i| {
        if (l.fills[i].height > 0) fill_rect(buffer, l.fills[i], &render_.utils.color(gauge.fill_color(g.fg, level)));
    }
}


fn fill_rect(buffer: *render_.Buffer, r: gauge.Rect, color: *const pixman.Color) void {
    if (r.width <= 0 or r.height <= 0) return;
    const rect = [_]pixman.Rectangle16 {
        .{ .x = @intCast(r.x), .y = @intCast(r.y), .width = @intCast(r.width), .height = @intCast(r.height) },
    };
    _ = pixman.Image.fillRectangles(.src, buffer.image, color, 1, &rect);
}


fn show(self: *Self) !void {
    std.debug.assert(!self.hidden);

    log.debug("<{*}> show", .{ self });

    const wl_surface = try ctx.wl_compositor.createSurface();
    errdefer wl_surface.destroy();

    try self.shell_surface.init(wl_surface, .{ .bar = self });
    errdefer self.shell_surface.deinit();

    const wp_viewport = try ctx.wp_viewporter.getViewport(wl_surface);
    errdefer wp_viewport.destroy();

    const wp_fractional_scale = try ctx.wp_fractional_scale_manager.getFractionalScale(wl_surface);
    errdefer wp_fractional_scale.destroy();

    try self.static_component.init(wl_surface);
    errdefer self.static_component.deinit();

    try self.dynamic_component.init(wl_surface);
    errdefer self.dynamic_component.deinit();

    self.wl_surface = wl_surface;
    self.wp_viewport = wp_viewport;
    self.wp_fractional_scale = wp_fractional_scale;
    wp_fractional_scale.setListener(*Self, wp_fractional_scale_listener, self);
    self.damage(.all);

    if (ctx.cfg.bar.status) |area| {
        if (area.data != .text and !ctx.is_listening_status()) {
            ctx.start_listening_status();
        }
    }
}


fn hide(self: *Self) void {
    std.debug.assert(self.hidden);

    log.debug("<{*}> hide", .{ self });

    tooltip.forget(self);
    self.widget_rects.clearRetainingCapacity();
    self.tray_rects.clearRetainingCapacity();

    self.static_component.deinit();
    self.static_component = undefined;

    self.dynamic_component.deinit();
    self.dynamic_component = undefined;

    self.wp_viewport.destroy();
    self.wp_viewport = undefined;

    self.wp_fractional_scale.destroy();
    self.wp_fractional_scale = undefined;

    self.shell_surface.deinit();
    self.shell_surface = undefined;

    self.wl_surface.destroy();
    self.wl_surface = undefined;
}


fn wp_fractional_scale_listener(wp_fractional_scale: *wp.FractionalScaleV1, event: wp.FractionalScaleV1.Event, bar: *Self) void {
    std.debug.assert(wp_fractional_scale == bar.wp_fractional_scale);

    switch (event) {
        .preferred_scale => |data| {
            log.debug("<{*}> preferred_scale: {}", .{ bar, data.scale });

            if (data.scale != bar.scale) {
                bar.scale = data.scale;
                bar.reload_font();
                bar.damage(.all);
            }
        }
    }
}


fn next_buffer(self: *Self, @"type": enum { static, dynamic }, width: i32, height_: i32) ?*render_.Buffer {
    log.debug("<{*}> get buffer for {s}", .{ self, @tagName(@"type") });

    const component =  &switch (@"type") {
        .static => self.static_component,
        .dynamic => self.dynamic_component,
    };
    const buffer = component.next_buffer() orelse {
        log.warn("<{*}> next_buffer return null", .{ self });
        return null;
    };
    buffer.init(width, height_) catch |err| {
        log.err("<{*}> init buffer for {s} rendering failed: {}", .{ self, @tagName(@"type"), err });
        return null;
    };
    return buffer;
}
