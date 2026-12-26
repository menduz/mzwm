const Self = @This();

const build_options = @import("build_options");
const std = @import("std");
const fs = std.fs;
const fmt = std.fmt;
const mem = std.mem;
const log = std.log.scoped(.seat);

const xkbcommon = @import("xkbcommon");
const Keysym = xkbcommon.Keysym;
const wayland = @import("wayland");
const wl = wayland.client.wl;
const wp = wayland.client.wp;
const river = wayland.client.river;

const config = @import("config");

const types = @import("types.zig");
const binding = @import("binding.zig");
const widgets = @import("widgets.zig");
const tooltip = @import("tooltip.zig");
const sandbox_info = @import("sandbox_info.zig");
const Output = @import("output.zig");
const Window = @import("window.zig");
const Context = @import("context.zig");
const ShellSurface = @import("shell_surface.zig");
const floating_zig = @import("lib").window.floating;
const refocus_zig = @import("lib").focus.refocus;
const decoration_zig = @import("lib").decoration;
const drag_zig = @import("lib").window.drag;
const split_tree = @import("lib").tabs.split_tree;
const tabs_zig = @import("lib").tabs;
const pointer_op = @import("lib").window.pointer_op;
const hover_focus = @import("lib").focus.hover;
const SandboxLabel = if (build_options.bar_enabled) @import("decoration/sandbox_label.zig") else void;
const TitleBar = if (build_options.bar_enabled) @import("decoration/title_bar.zig") else void;

const ctx = Context.get();


link: wl.list.Link = undefined,

wl_seat: ?*wl.Seat = null,
wl_pointer: ?*wl.Pointer = null,
cursor_shape_device: ?*wp.CursorShapeDeviceV1 = null,
rwm_seat: *river.SeatV1,
rwm_layer_shell_seat: *river.LayerShellSeatV1,
rwm_xkb_binding_seat: *river.XkbBindingsSeatV1,

mode_buffer: [16]u8 = undefined,
mode: ?[]const u8 = null,
chorded: struct {
    state: enum {
        entering,
        enabled,
        exiting,
        disabled,
    } = .disabled,
    quit_mode: enum {
        once_pressed,
        once_bound_pressed,
        once_unbound_pressed,
    },
} = .{ .state = .disabled, .quit_mode = .once_pressed },
// .none until the first wl_pointer.button event. A river interaction event
// can come before it, for example with a new virtual pointer.
button: types.Button = .none,
focus_exclusive: bool = false,
previous_focused: union(enum) {
    none,
    window: *Window,
    output: *Output,
} = .none,
/// Clear the focus once after a window closes. Refer to refocus.zig.
refocus: refocus_zig.State = .{},
/// A press on the title bar of this window, or on its title in the bar. The
/// next manage sequence starts to move it, as the pointer_move binding does.
decoration_move: ?struct {
    window: *Window,
    from_bar: bool = false,
    /// The press was on a tab of the tab bar.
    tab: bool = false,
    /// The title area of the bar showed the tag and the tabs of the host
    /// window of the window (HW12): the move is of the host window (HW21).
    /// Refer to drag.moves_host.
    bar_tabs: bool = false,
} = null,
/// A press on the border of this window. The next manage sequence starts to
/// resize it. Refer to border_resize.zig.
decoration_resize: ?struct {
    window: *Window,
    direction: Window.ResizeDirection,
} = null,
/// A press on the band between two panes of a host window: the next manage
/// sequence starts a drag of the ratio of the split (HW15). Refer to
/// host.zig.
decoration_band: ?struct { window: *Window, band: Window.Host.Tree.Band } = null,
/// A press on the tab of a window that does not move (fullscreen,
/// maximized): the next manage sequence shows the window. Refer to HW9 of
/// FEATURES.md.
decoration_press: ?*Window = null,
/// A middle click on a tab: the tab under the press of the middle button,
/// and the window to close after the release on the same tab; the next
/// manage sequence closes it. Refer to tabs.zig and HW24 of FEATURES.md.
tab_middle: tabs_zig.MiddleClick(*Window) = .{},
tab_close: ?*Window = null,
/// The interactive pointer operation and the window that owns it. River
/// runs the operation until op_end in a manage sequence, so the events of
/// the operation go to this window, never to the focused one, and the
/// close of this window cancels the operation (`op_cancel`). Refer to
/// pointer_op.zig and FEATURES.md DR7.
op: pointer_op.State(*Window) = .{},
/// The edges of the border under the pointer that the cursor shows. null:
/// the cursor of kwm is the default cursor.
border_cursor: ?Window.ResizeDirection = null,
pointer_position: struct {
    x: i32 = 0,
    y: i32 = 0,
    new: bool = false,
} = .{},
window_below_pointer: struct {
    window: ?*Window = null,
    new: bool = false,
} = .{},
has_pointer_interaction: bool = false,
/// The modifiers that river sends modifiers_update for, for the overlay:
/// Super, and all modifiers while Super is down. Refer to overlay.zig. Also
/// Alt, while the pointer is on the name of a sandbox. Refer to tooltip.zig.
modifiers_watched: u32 = 0,
/// Alt is down. This is correct only while river tells kwm about Alt
/// (modifiers_watched); else it is false.
alt: bool = false,
/// The surface of kwm under the pointer, from wl_pointer, for the widgets.
pointer_surface: ?*wl.Surface = null,
pointer_surface_x: i32 = 0,
pointer_surface_y: i32 = 0,
unhandled_actions: std.ArrayList(binding.Action) = undefined,
xkb_bindings: std.StringHashMap(std.ArrayList(*binding.XkbBinding)) = undefined,
pointer_bindings: std.StringHashMap(std.ArrayList(*binding.PointerBinding)) = undefined,


pub fn create(rwm_seat: *river.SeatV1) !*Self {
    const seat = try ctx.gpa.create(Self);
    errdefer ctx.gpa.destroy(seat);

    defer log.debug("<{*}> created", .{ seat });

    const rwm_layer_shell_seat = try ctx.rwm_layer_shell.getSeat(rwm_seat);
    errdefer rwm_layer_shell_seat.destroy();
    const rwm_xkb_binding_seat = try ctx.rwm_xkb_bindings.getSeat(rwm_seat);

    seat.* = .{
        .rwm_seat = rwm_seat,
        .rwm_layer_shell_seat = rwm_layer_shell_seat,
        .rwm_xkb_binding_seat = rwm_xkb_binding_seat,
        .unhandled_actions = try .initCapacity(ctx.gpa, 2),
        .xkb_bindings = .init(ctx.gpa),
        .pointer_bindings = .init(ctx.gpa),
    };
    seat.link.init();

    seat.refresh_xursor_theme();
    seat.create_bindings();

    rwm_seat.setListener(*Self, rwm_seat_listener, seat);
    rwm_layer_shell_seat.setListener(*Self, rwm_layer_shell_seat_listener, seat);
    rwm_xkb_binding_seat.setListener(*Self, rwm_xkb_binding_seat_listener, seat);

    return seat;
}


pub fn destroy(self: *Self) void {
    defer log.debug("<{*}> destroyed", .{ self });

    self.link.remove();
    if (self.wl_seat) |wl_seat| wl_seat.destroy();
    if (self.wl_pointer) |wl_pointer| wl_pointer.destroy();
    if (self.cursor_shape_device) |cursor_shape_device| cursor_shape_device.destroy();
    self.rwm_seat.destroy();
    self.rwm_layer_shell_seat.destroy();

    self.clear_bindings();
    self.xkb_bindings.deinit();
    self.pointer_bindings.deinit();

    self.unhandled_actions.deinit(ctx.gpa);

    ctx.gpa.destroy(self);
}


pub fn toggle_bindings(self: *Self, mode: []const u8, flag: bool) void {
    log.debug("<{*}> toggle binding: (mode: {s}, flag: {})", .{ self, mode, flag });

    if (self.xkb_bindings.get(mode)) |list| {
        for (list.items) |xkb_binding| {
            if (flag) {
                xkb_binding.enable();
            } else {
                xkb_binding.disable();
            }
        }
    }

    if (self.pointer_bindings.get(mode)) |list| {
        for (list.items) |pointer_binding| {
            if (flag) {
                pointer_binding.enable();
            } else {
                pointer_binding.disable();
            }
        }
    }
}


fn resize_shape(direction: Window.ResizeDirection) wp.CursorShapeDeviceV1.Shape {
    return
        if (direction.horizontal == null)
            switch (direction.vertical.?) {
                .forward => .s_resize,
                .reverse => .n_resize,
            }
        else if (direction.vertical == null)
            switch (direction.horizontal.?) {
                .forward => .e_resize,
                .reverse => .w_resize,
            }
        else
            switch (direction.vertical.?) {
                .forward => switch (direction.horizontal.?) {
                    .forward => .se_resize,
                    .reverse => .sw_resize,
                },
                .reverse => switch (direction.horizontal.?) {
                    .forward => .ne_resize,
                    .reverse => .nw_resize,
                },
            };
}


/// The operation starts on `window`: op_start_pointer. false: an operation
/// runs (river ignores a second one), and `window` gets no operation.
/// Refer to pointer_op.zig and FEATURES.md DR7.
pub fn op_start(self: *Self, window: *Window, @"type": union(enum) { move, resize: Window.ResizeDirection }) bool {
    if (!self.op.start(window)) {
        log.debug("<{*}> op begin for {*} refused: an operation runs", .{ self, window });
        return false;
    }
    log.debug("<{*}> op begin for {*}", .{ self, window });

    if (self.cursor_shape_device) |cursor_shape_device| {
        cursor_shape_device.setShape(0, switch (@"type") {
            .move => .move,
            .resize => |direction| resize_shape(direction),
        });
    }
    self.border_cursor = null;

    self.rwm_seat.opStartPointer();
    return true;
}


/// The operation ends: op_end, in a manage sequence.
pub fn op_end(self: *Self) void {
    log.debug("<{*}> op end", .{ self });

    self.op.end();
    if (self.cursor_shape_device) |cursor_shape_device| {
        cursor_shape_device.setShape(0, .default);
    }
    self.border_cursor = null;

    self.rwm_seat.opEnd();
}


/// `window` closes: its operation ends in the next manage sequence. River
/// runs the operation until op_end, and until then the events of the
/// operation have no window (op_delta changes nothing). Refer to
/// pointer_op.zig and FEATURES.md DR7.
pub fn op_cancel(self: *Self, window: *Window) void {
    if (!self.op.cancel(window)) return;
    log.debug("<{*}> {*} closes: cancel its operation", .{ self, window });
    ctx.manage_dirty(@src());
}


pub fn manage(self: *Self) void {
    defer log.debug("<{*}> managed", .{ self });

    defer self.pointer_position.new = false;

    // The window of the operation closed: op_end. Refer to op_cancel.
    if (self.op.take_ending()) self.op_end();

    // A press on the tab of a window that does not move shows it.
    if (self.decoration_press) |window| {
        self.decoration_press = null;
        self.window_interaction(window);
    }

    // A middle click on a tab closes the window of the tab (HW24), as the
    // close button does.
    if (self.tab_close) |window| {
        self.tab_close = null;
        window.close_button();
    }

    // A press on a decoration of a floating window moves it.
    if (self.decoration_move) |move| {
        self.decoration_move = null;
        self.window_interaction(move.window);
        move.window.prepare_move(.{ .start = .{ .seat = self, .from_bar = move.from_bar, .tab = move.tab, .bar_tabs = move.bar_tabs } });
    }

    // A press on the band between two panes changes the ratio of the split.
    if (self.decoration_band) |band| {
        self.decoration_band = null;
        self.window_interaction(band.window);
        band.window.prepare_band(.{ .start = .{ .seat = self, .band = band.band } });
    }

    // A press on the border of a window resizes it.
    if (self.decoration_resize) |resize| {
        self.decoration_resize = null;
        self.window_interaction(resize.window);
        resize.window.prepare_resize(.{ .start = .{ .seat = self, .direction = resize.direction } });
    }

    // TODO: https://codeberg.org/river/river/issues/1317
    // if ctx.cfg.sloppy_focus is true, once pointer activity, check window_below_pointer.new,
    // if true, focus the window below pointer and reset window_below_pointer.new to false
    if (ctx.cfg.sloppy_focus and self.window_below_pointer.new and self.pointer_position.new) {
        defer self.window_below_pointer.new = false;

        const window = self.window_below_pointer.window.?;

        // Refer to focus/hover.zig: a collapsed window of the deck layout,
        // or a workspace where all windows float, needs a click.
        if (hover_focus.focuses(ctx.cfg.sloppy_focus, .{
            .collapsed = window.collapsed,
            .tiled_windows = tiled_windows(window),
        })) ctx.focus(window, window.managed_by_layout());
    }

    const had_actions = self.unhandled_actions.items.len > 0;
    self.handle_actions();
    // The actions can change the tags under the pointer: the menu of the
    // layouts follows without a move of the pointer. Refer to tag_menu.zig.
    if (had_actions) self.hover_widget();

    // modifiers_watch is part of the manage sequence. river 0.5 has it in
    // version 3 of river_xkb_bindings_v1.
    var watch: u32 = 0;
    if (comptime build_options.overlay_enabled) {
        if (ctx.cfg.overlay.enabled) watch |= @import("overlay.zig").watched_modifiers();
    }
    if (comptime build_options.bar_enabled) {
        if (tooltip.watches_alt(self)) watch |= sandbox_info.alt_modifier;
    }
    if (watch != self.modifiers_watched and self.rwm_xkb_binding_seat.getVersion() >= 3) {
        self.rwm_xkb_binding_seat.modifiersWatch(@bitCast(watch));
        self.modifiers_watched = watch;
        // Without the watch, river does not tell when Alt goes up.
        if (watch & sandbox_info.alt_modifier == 0) self.alt = false;
    }

    if (self.chorded.state != .enabled) {
        if (self.chorded.state == .exiting) {
            log.debug("<{*}> exiting chorded", .{ self });

            // restore mode
            self.toggle_bindings(ctx.mode, false);
            ctx.switch_mode(self.mode.?);

            // reset self.mode, sync with context.mode later
            self.mode = null;

            self.chorded.state = .disabled;
        }

        if (self.mode == null or !mem.eql(u8, self.mode.?, ctx.mode)) {
            self.toggle_bindings(ctx.mode, true);
            if (self.mode) |mode| self.toggle_bindings(mode, false);

            if (self.chorded.state == .entering) {
                log.debug("<{*}> entering chorded", .{ self });

                self.chorded.state = .enabled;
            } else {
                self.mode = fmt.bufPrint(&self.mode_buffer, "{s}", .{ ctx.mode }) catch unreachable;
            }
        }
    }

    if (self.chorded.state == .enabled and self.chorded.quit_mode != .once_bound_pressed){
        self.rwm_xkb_binding_seat.ensureNextKeyEaten();
    }
}


pub fn try_focus(self: *Self) void {
    log.debug("<{*}> try focus", .{ self });

    if (self.focus_exclusive) return;

    defer self.has_pointer_interaction = false;

    if (ctx.focused_window()) |window| focus_window: {
        if (window.geometry_undefined) break :focus_window;

        defer self.previous_focused = .{ .window = window };

        if (!self.has_pointer_interaction) switch (ctx.cfg.cursor_warp) {
            .none => {},
            .on_output_changed => blk: {
                switch (self.previous_focused) {
                    .none => {},
                    .window => |w| if (w.output == window.output) break :blk,
                    .output => |o| if (o == window.output) break :blk,
                }

                if (window.output) |output| {
                    self.warp_cursor(.{ .output = output });
                }
            },
            .on_focus_changed => blk: {
                switch (self.previous_focused) {
                    .none, .output => {},
                    .window => |w| if (w == window) break :blk,
                }

                self.warp_cursor(.{ .window = window });
            }
        };

        // if there are any window fullscreen on output, focus it first
        const fullscreen_window =
            if (window.output) |output|
                output.fullscreen_window()
            else null;
        switch (self.refocus.request()) {
            .focus => self.rwm_seat.focusWindow((fullscreen_window orelse window).rwm_window),
            .clear => {
                log.debug("<{*}> clear focus, then focus {*} in the next manage sequence", .{ self, window });
                self.rwm_seat.clearFocus();
                ctx.manage_dirty(@src());
            },
        }
    } else {
        if (ctx.current_output) |output| {
            defer self.previous_focused = .{ .output = output };

            if (!self.has_pointer_interaction and ctx.cfg.cursor_warp != .none) blk: {
                switch (self.previous_focused) {
                    .none => {},
                    .window => |w| if (w.output == output) break :blk,
                    .output => |o| if (o == output) break :blk,
                }

                self.warp_cursor(.{ .output = output });
            }
        } else {
            self.previous_focused = .none;
        }

        self.refocus.cleared();
        self.rwm_seat.clearFocus();
    }
}


pub fn append_action(self: *Self, action: binding.Action) void {
    log.debug("<{*}> append action: {s}", .{ self, @tagName(action) });

    self.unhandled_actions.append(ctx.gpa, action) catch |err| {
        log.err("<{*}> append action failed: {}", .{ self, err });
        return;
    };
}


pub fn refresh_xursor_theme(self: *Self) void {
    log.debug("<{*}> refresh xcursor theme", .{ self });

    if (ctx.cfg.xcursor_theme) |xcursor_theme| {
        log.debug(
            "<{*}> set xcursor theme: (name: {s}, size: {})",
            .{ self, xcursor_theme.name, xcursor_theme.size }
        );

        self.rwm_seat.setXcursorTheme(xcursor_theme.name, xcursor_theme.size);
    }
}


pub fn create_bindings(self: *Self) void {
    log.debug("<{*}> create bindings", .{ self });

    for (ctx.cfg.bindings.key) |key_binding| {
        const mode = key_binding.mode orelse config.default_mode;
        if (!self.xkb_bindings.contains(mode)) {
            self.xkb_bindings.put(mode, .empty) catch |err| {
                log.err("<{*}> put a new xkb binding list failed: {}", .{ self, err });
                continue;
            };
        }
        const list = self.xkb_bindings.getPtr(mode).?;

        list.append(
            ctx.gpa,
            binding.XkbBinding.create(
                self,
                key_binding.layout,
                keysym_from_name(key_binding.keysym) orelse {
                    log.warn("ambiguous keysym name '{s}'", .{ key_binding.keysym });
                    continue;
                },
                to_river_modifiers(key_binding.modifiers),
                key_binding.event,
            ) catch |err| {
                log.err("<{*}> create xkb binding failed: {}", .{ self, err });
                continue;
            },
        ) catch |err| {
            log.err("<{*}> append xkb binding failed: {}", .{ self, err });
            continue;
        };

        log.debug(
            "<{*}> append key binding: (mode: {s}, keysym: {s}, modifiers: (shift: {}, ctrl: {}, mod1: {}, mod3: {}, mod4: {}, mod5: {}), event: {any})",
            .{
                self,
                mode,
                key_binding.keysym,
                key_binding.modifiers.shift,
                key_binding.modifiers.ctrl,
                key_binding.modifiers.mod1,
                key_binding.modifiers.mod3,
                key_binding.modifiers.mod4,
                key_binding.modifiers.mod5,
                key_binding.event,
            },
        );
    }

    for (ctx.cfg.bindings.pointer) |pointer_binding| {
        const mode = pointer_binding.mode orelse config.default_mode;
        if (!self.pointer_bindings.contains(mode)) {
            self.pointer_bindings.put(mode, .empty) catch |err| {
                log.err("<{*}> put a new pointer binding list failed: {}", .{ self, err });
                continue;
            };
        }
        const list = self.pointer_bindings.getPtr(mode).?;

        list.append(
            ctx.gpa,
            binding.PointerBinding.create(
                self,
                @intFromEnum(pointer_binding.button),
                to_river_modifiers(pointer_binding.modifiers),
                pointer_binding.event,
            ) catch |err| {
                log.err("<{*}> create pointer binding failed: {}", .{ self, err });
                continue;
            },
        ) catch |err| {
            log.err("<{*}> append pointer binding failed: {}", .{ self, err });
            continue;
        };

        log.debug(
            "<{*}> append pointer binding: (mode: {s}, button: {s}, modifiers: (shift: {}, ctrl: {}, mod1: {}, mod3: {}, mod4: {}, mod5: {}), event: {any})",
            .{
                self,
                mode,
                @tagName(pointer_binding.button),
                pointer_binding.modifiers.shift,
                pointer_binding.modifiers.ctrl,
                pointer_binding.modifiers.mod1,
                pointer_binding.modifiers.mod3,
                pointer_binding.modifiers.mod4,
                pointer_binding.modifiers.mod5,
                pointer_binding.event,
            },
        );
    }
}


pub fn clear_bindings(self: *Self) void {
    log.debug("<{*}> clear bindings", .{ self });

    {
        var it = self.xkb_bindings.iterator();
        while (it.next()) |pair| {
            for (pair.value_ptr.items) |xkb_binding| {
                xkb_binding.destroy();
            }
            pair.value_ptr.deinit(ctx.gpa);
        }
        self.xkb_bindings.clearRetainingCapacity();
    }

    {
        var it = self.pointer_bindings.iterator();
        while (it.next()) |pair| {
            for (pair.value_ptr.items) |pointer_binding| {
                pointer_binding.destroy();
            }
            pair.value_ptr.deinit(ctx.gpa);
        }
        self.pointer_bindings.clearRetainingCapacity();
    }
}


fn warp_cursor(self: *Self, dest: union(enum) { window: *Window, output: *Output }) void {
    switch (dest) {
        .window => |window| log.debug("<{*}> warp cursor to {*}", .{ self, window }),
        .output => |output| log.debug("<{*}> warp cursor to {*}", .{ self, output }),
    }

    const x, const y = switch (dest) {
        .window => |window| blk: {
            if (window.output) |output| {
                const x = window.x + @divFloor(window.width, 2);
                const y = window.y + @divFloor(window.height, 2);
                const abs_x = output.exclusive_x() + @max(0, @min(output.exclusive_width(), x));
                const abs_y = output.exclusive_y() + @max(0, @min(output.exclusive_height(), y));
                const pointer_x = self.pointer_position.x;
                const pointer_y = self.pointer_position.y;
                // if pointer already within the window, skip
                if (
                    @abs(pointer_x - abs_x) < @divFloor(window.width, 2) + ctx.cfg.border.width + 1
                    and
                    @abs(pointer_y - abs_y) < @divFloor(window.height, 2) + ctx.cfg.border.width + 1
                ) {
                    return;
                }
                break :blk .{ abs_x, abs_y };
            } else return;
        },
        .output => |output| .{
            output.exclusive_x() + @divFloor(output.exclusive_width(), 2),
            output.exclusive_y() + @divFloor(output.exclusive_height(), 2),
        },
    };
    self.rwm_seat.pointerWarp(x, y);
}


fn handle_actions(self: *Self) void {
    defer self.unhandled_actions.clearRetainingCapacity();

    var i: usize = 0;
    while (i < self.unhandled_actions.items.len) : (i += 1) {
        const action = self.unhandled_actions.items[i];

        switch (action) {
            .quit => |data| {
                if (data.hook) |argv| ctx.register_quit_hook(argv, data.exit_session)
                else ctx.quit(data.exit_session);
            },
            .close => {
                if (ctx.focused_window()) |window| {
                    window.prepare_close();
                }
            },
            .spawn => |data| {
                ctx.spawn(data.argv);
            },
            .spawn_shell => |data| {
                ctx.spawn_shell(data.cmd);
            },
            .move => |data| {
                if (ctx.focused_window()) |window| {
                    window.ensure_floating();
                    switch (data.step) {
                        .horizontal => |offset| window.move(window.x+offset, null),
                        .vertical => |offset| window.move(null, window.y+offset),
                    }
                }
            },
            .resize => |data| {
                if (ctx.focused_window()) |window| {
                    window.ensure_floating();
                    // The limits of a resize by the user, and only the
                    // directions that the client lets change. Refer to
                    // border_resize.zig.
                    switch (data.step) {
                        .horizontal => |offset| if (!window.size_hint.fixed_width()) {
                            const width = window.user_size(.horizontal, window.width, offset);
                            window.move(window.x-@divFloor(width-window.width, 2), null);
                            window.resize(width, null);
                        },
                        .vertical => |offset| if (!window.size_hint.fixed_height()) {
                            const height = window.user_size(.vertical, window.height, offset);
                            window.move(null, window.y-@divFloor(height-window.height, 2));
                            window.resize(null, height);
                        }
                    }
                }
            },
            .pointer_move => {
                if (self.window_below_pointer.window) |window| {
                    self.window_interaction(window);
                    window.ensure_floating();
                    window.prepare_move(.{ .start = .{ .seat = self } });
                }
            },
            .pointer_resize => {
                if (self.window_below_pointer.window) |window| {
                    self.window_interaction(window);
                    window.ensure_floating();
                    window.prepare_resize(.{
                        .start = .{
                            .seat = self,
                            .direction = .{
                                .horizontal = .forward,
                                .vertical = .forward
                            }
                        }
                    });
                }
            },
            .snap => |data| {
                if (ctx.focused_window()) |window| {
                    window.ensure_floating();
                    window.snap_to(data.edge);
                }
            },
            .switch_mode => |data| {
                if (data.auto_quit != .disabled) {
                    self.chorded.state = switch (self.chorded.state) {
                        .entering => {
                            log.warn("<{*}> try repeatly entering chorded", .{ self });
                            continue;
                        },
                        .enabled => {
                            log.warn("<{*}> try recursively entering chorded", .{ self });
                            continue;
                        },
                        .exiting => blk: {
                            if (!mem.eql(u8, data.mode, ctx.mode)) {
                                self.toggle_bindings(ctx.mode, false);
                                self.toggle_bindings(data.mode, true);
                            }
                            break :blk .enabled;
                        },
                        .disabled => .entering,
                    };
                    self.chorded.quit_mode = switch (data.auto_quit) {
                        .disabled => unreachable,
                        inline else => |mode| @field(
                            @TypeOf(self.chorded.quit_mode),
                            @tagName(mode)
                        ),
                    };

                    ctx.switch_mode(data.mode);
                } else if (self.chorded.state == .disabled) {
                    ctx.switch_mode(data.mode);
                } else {
                    self.mode = fmt.bufPrint(&self.mode_buffer, "{s}", .{ data.mode }) catch unreachable;
                }
            },
            .focus_iter => |data| {
                ctx.focus_iter(data.direction, data.skip);
            },
            .focus_output_iter => |data| {
                ctx.focus_output_iter(data.direction);
            },
            .send_to_output => |data| {
                if (ctx.focused_window()) |window| {
                    ctx.send_to_output(window, data.direction);
                }
            },
            .swap => |data| {
                ctx.swap(data.direction);
            },
            .toggle_maximize => {
                if (ctx.focused_window()) |window| {
                    window.toggle_maximize(null);
                }
            },
            .toggle_fullscreen => |data| {
                ctx.toggle_fullscreen(data.in_window);
            },
            .set_output_tag => |data| {
                if (ctx.current_output) |output| {
                    output.set_tag(data.tag.of(.{ .output = output }));
                }
            },
            .set_window_tag => |data| {
                if (ctx.focused_window()) |window| {
                    const new_tag = data.tag.of(.{ .window = window });
                    window.set_tag(new_tag);
                    if (data.focus_follow) {
                        if (window.output) |output| {
                            output.set_tag(new_tag);
                        }
                    }
                }
            },
            .toggle_output_tag => |data| {
                if (ctx.current_output) |output| {
                    output.toggle_tag(data.mask);
                }
            },
            .toggle_window_tag => |data| {
                if (ctx.focused_window()) |window| {
                    window.toggle_tag(data.mask);
                }
            },
            .switch_to_previous_tag => {
                if (ctx.current_output) |output| {
                    output.switch_to_previous_tag();
                }
            },
            .toggle_floating => {
                if (ctx.focused_window()) |window| {
                    window.toggle_floating(null);
                    if (floating_zig.centers_on_toggle(window.floating, window.floating_geometry != null)) {
                        window.center();
                    }
                }
            },
            .toggle_sticky => {
                if (ctx.focused_window()) |window| {
                    window.toggle_sticky();
                }
            },
            .toggle_swallow => {
                if (ctx.focused_window()) |window| {
                    window.toggle_swallow();
                }
            },
            .tab_focus => |data| {
                if (ctx.focused_window()) |window| if (window.host) |host| {
                    ctx.focus(host.step(if (data.direction == .forward) 1 else -1), true);
                };
            },
            .tab_detach => {
                if (ctx.focused_window()) |window| window.detach_tab();
            },
            .tab_attach => |data| {
                if (ctx.focused_window()) |window| window.attach_tab(data.direction);
            },
            .zoom => |data| {
                if (ctx.focused_window()) |window| {
                    if (window.floating) continue;

                    if (window.output) |output| {
                        switch (output.current_layout()) {
                            .tile, .deck, .centered_master => {
                                if (!data.swap) {
                                    ctx.focus(window, true);
                                    ctx.shift_to_head(window);
                                    continue;
                                }

                                var master = output.master_window() orelse continue;
                                var new_master = if (window != master) window
                                    else ctx.focused_before(window, true) orelse continue;

                                // ensure the old master immediately behind the new master in focus_stack
                                ctx.focus(master, true);
                                ctx.focus(new_master, true);

                                // swap old master with new master
                                master.link.swapWith(&new_master.link);
                            },
                            .scroller => window.scroller_x = .center,
                            else => {}
                        }
                    }
                }
            },
            .focus_master_return => {
                if (ctx.focused_window()) |window| {
                    if (window.floating) continue;
                    if (window.output) |output| {
                        switch (output.current_layout()) {
                            .tile, .deck, .centered_master => {
                                const master = output.master_window() orelse continue;
                                ctx.focus(
                                    if (window != master) master
                                    else ctx.focused_before(window, true) orelse continue,
                                    true,
                                );
                            },
                            else => {}
                        }
                    }
                }
            },
            .switch_layout => |data| {
                if (ctx.current_output) |output| {
                    output.set_current_layout(data.layout);
                }
            },
            .flex => {
                if (ctx.current_output) |output| output.prepare_flex();
            },
            .switch_to_previous_layout => {
                if (ctx.current_output) |output| {
                    output.switch_to_previous_layout();
                }
            },
            .cycle_layout => |data| {
                if (ctx.current_output) |output| {
                    output.cycle_layout(data.direction);
                }
            },
            .toggle_bar => {
                if (comptime build_options.bar_enabled) {
                    if (ctx.current_output) |output| {
                        output.bar.toggle();
                    }
                } else {
                    log.warn("`toggle_bar` while bar disabled", .{});
                }
            },

            .modify_nmaster => |data| {
                if (ctx.current_output) |output| {
                    switch (output.current_layout()) {
                        .tile => |tile| switch (data.change) {
                            .increase => tile.nmaster += 1,
                            .decrease => tile.nmaster = @max(1, tile.nmaster-1),
                        },
                        .deck => |deck| switch (data.change) {
                            .increase => deck.nmaster += 1,
                            .decrease => deck.nmaster = @max(1, deck.nmaster-1),
                        },
                        .centered_master => |centered_master| switch (data.change) {
                            .increase => centered_master.nmaster += 1,
                            .decrease => centered_master.nmaster = @max(1, centered_master.nmaster-1),
                        },
                        else => {}
                    }
                }
            },
            .modify_mfact => |data| {
                if (ctx.current_output) |output| {
                    switch (output.current_layout()) {
                        .tile => |tile| {
                            const mfact = switch (data.change) {
                                .set => |mfact| mfact,
                                .step => |step| tile.mfact + step,
                            };
                            tile.mfact = @min(1, @max(0, mfact));
                        },
                        .deck => |deck| {
                            const mfact = switch (data.change) {
                                .set => |mfact| mfact,
                                .step => |step| deck.mfact + step,
                            };
                            deck.mfact = @min(1, @max(0, mfact));
                        },
                        .scroller => {
                            if (ctx.focus_top_in(output, false)) |window| {
                                const mfact = switch (data.change) {
                                    .set => |mfact| mfact,
                                    .step => |step| window.scroller_mfact + step,
                                };
                                window.scroller_mfact = @min(1, @max(0, mfact));
                            }
                        },
                        .centered_master => |centered_master| {
                            const mfact = switch (data.change) {
                                .set => |mfact| mfact,
                                .step => |step| centered_master.mfact + step,
                            };
                            centered_master.mfact = @min(1, @max(0, mfact));
                        },
                        else => {},
                    }
                }
            },
            .modify_gap => |data| {
                if (ctx.current_output) |output| {
                    switch (output.current_layout()) {
                        .tile => |tile| tile.inner_gap = @max(ctx.cfg.border.width*2, tile.inner_gap+data.step),
                        .grid => |grid| grid.inner_gap = @max(ctx.cfg.border.width*2, grid.inner_gap+data.step),
                        .monocle => |monocle| monocle.gap = @max(ctx.cfg.border.width*2, monocle.gap+data.step),
                        .deck => |deck| deck.inner_gap = @max(ctx.cfg.border.width*2, deck.inner_gap+data.step),
                        .scroller => |scroller| scroller.inner_gap = @max(ctx.cfg.border.width*2, scroller.inner_gap+data.step),
                        .centered_master => |centered_master| centered_master.inner_gap = @max(ctx.cfg.border.width*2, centered_master.inner_gap+data.step),
                        .float => {},
                    }
                }
            },
            .modify_master_location => |data| {
                if (ctx.current_output) |output| blk: {
                    switch (output.current_layout()) {
                        .tile => |tile| tile.master_location = data.location,
                        .deck => |deck| deck.master_location = data.location,
                        else => break :blk,
                    }
                    if (comptime build_options.bar_enabled) {
                        output.bar.damage(.layout);
                    }
                }
            },
            .toggle_grid_direction => {
                if (ctx.current_output) |output| {
                    switch (output.current_layout()) {
                        .grid => |grid| {
                            grid.direction = switch (grid.direction) {
                                .horizontal => .vertical,
                                .vertical => .horizontal,
                            };
                            if (comptime build_options.bar_enabled) {
                                output.bar.damage(.layout);
                            }
                        },
                        else => {}
                    }
                }
            },
            .toggle_centered_master_direction => {
                if (ctx.current_output) |output| {
                    switch (output.current_layout()) {
                        .centered_master => |centered_master| {
                            centered_master.direction = switch (centered_master.direction) {
                                .horizontal => .vertical,
                                .vertical => .horizontal,
                            };
                            if (comptime build_options.bar_enabled) {
                                output.bar.damage(.layout);
                            }
                        },
                        else => {}
                    }
                }
            },
            .toggle_auto_swallow => {
                ctx.cfg.auto_swallow = !ctx.cfg.auto_swallow;
            },

            .reload_config => {
                ctx.reload_config();
            },

            .group => |group| {
                for (group.actions) |nested_action| {
                    self.append_action(nested_action);
                }
            },
        }
    }
}


/// The number of visible windows on the output of `window` that the layout
/// places.
fn tiled_windows(window: *Window) usize {
    const output = window.output orelse return 0;
    var count: usize = 0;
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |w| {
        if (w.is_visible_in(output) and w.managed_by_layout()) count += 1;
    }
    return count;
}


fn window_interaction(self: *Self, window: *Window) void {
    log.debug("<{*}> interaction with window {*}", .{ self, window });

    // A click on a window closes the tray menu, also on the focused window.
    ctx.dismiss_tray_menu();
    ctx.focus(window, true);
    self.has_pointer_interaction = true;
}


fn shell_surface_interaction(self: *Self, shell_surface: *ShellSurface) void {
    log.debug("<{*}> interaction with shell surface: {*}", .{ self, shell_surface });

    switch (shell_surface.type) {
        .layer_marker => unreachable,
        .bar => |bar| if (comptime build_options.bar_enabled) {
            log.debug("<{*}> interaction with {*}", .{ self, bar });

            ctx.set_current_output(bar.output);

            // A click that does not open a tray menu closes the tray menu.
            const opened = if (comptime build_options.tray_enabled)
                @import("tray/menu.zig").opened() else 0;
            bar.handle_click(self);
            if (comptime build_options.tray_enabled) {
                if (@import("tray/menu.zig").opened() == opened) ctx.dismiss_tray_menu();
            }
        } else unreachable,
        .background => |background| if (comptime build_options.background_enabled) {
            log.debug("<{*}> interaction with {*}", .{ self, background });

            ctx.set_current_output(background.output);
            ctx.dismiss_tray_menu();
        } else unreachable,
        .tooltip => if (comptime build_options.bar_enabled) tooltip.click(self.button),
        .overlay, .drop_preview => {},
    }

    self.has_pointer_interaction = true;
}


fn rwm_seat_listener(rwm_seat: *river.SeatV1, event: river.SeatV1.Event, seat: *Self) void {
    std.debug.assert(rwm_seat == seat.rwm_seat);

    switch (event) {
        .op_delta => |data| {
            log.debug("<{*}> op delta: (dx: {}, dy: {})", .{ seat, data.dx, data.dy });

            // The window of the operation, not the focused window: the
            // focus can change during the operation, and river sends
            // op_delta until op_end. Refer to pointer_op.zig.
            const window = seat.op.window orelse {
                log.debug("<{*}> op delta without an operation", .{ seat });
                return;
            };
            switch (window.operator) {
                .none => {
                    log.warn("<{*}> op delta for {*} without an operator", .{ seat, window });
                    return;
                },
                .move => |*op_data| {
                    if (op_data.seat == seat) {
                        op_data.dx = data.dx;
                        op_data.dy = data.dy;
                        // A tiled window stays in its place until the pointer
                        // goes far enough. Then it floats, with its size.
                        // A tab of a host window with other tabs (the press
                        // on the tab) goes along the tab bar first; it leaves
                        // the host window when the pointer goes far enough up
                        // or down: it floats, or, out of a floating host
                        // window, it gets a host window of its own and moves.
                        // A press on the tag or on the empty part of the tab
                        // bar, or the pointer binding, moves the host window
                        // with all its tabs: a tiled one floats with all of
                        // them (HW21 of FEATURES.md); so does a drag from the
                        // bar while it shows the tabs of the host window
                        // (HW12), out of its maximized state. Only a press on
                        // a tab, or a drag of the title of a window in the
                        // bar, moves the window alone. Refer to
                        // drag.moves_host and host.zig.
                        const tabbed = op_data.tab and (if (window.host) |host| (if (host.pane_of(window)) |pane| pane.tabs.len() > 1 else false) else false);
                        const whole_host = drag_zig.moves_host(.{ .tab = op_data.tab, .bar = op_data.from_bar, .bar_tabs = op_data.bar_tabs });
                        if (op_data.tiled) {
                            if (tabbed) window.drag_tab(op_data.pointer_x + data.dx);
                            if (!drag_zig.floats(if (tabbed) 0 else data.dx, data.dy, ctx.cfg.drag.float_distance)) return;
                            op_data.tiled = false;
                            if (!op_data.detach) {
                                window.float_from_drag(op_data.start_width, op_data.start_height, whole_host);
                            }
                        } else if (tabbed) {
                            window.drag_tab(op_data.pointer_x + data.dx);
                            if (!drag_zig.floats(0, data.dy, ctx.cfg.drag.float_distance)) return;
                            log.debug("<{*}> leaves its floating host window by a drag", .{ window });
                            window.leave_host();
                            window.update_host(.own);
                            ctx.manage_dirty(@src());
                        }
                        // A drag from the bar: the window (or the host
                        // window with all its tabs) goes under the pointer
                        // once, and the move continues from there.
                        if (op_data.detach) {
                            op_data.detach = false;
                            window.detach_from_bar(
                                op_data.start_x,
                                op_data.start_width,
                                op_data.start_height,
                                op_data.full,
                                op_data.pointer_x,
                                op_data.pointer_x + data.dx,
                                op_data.pointer_y + data.dy,
                                whole_host,
                            );
                            op_data.start_x = window.x - data.dx;
                            op_data.start_y = window.y - data.dy;
                        }
                        window.move(
                            op_data.start_x+data.dx,
                            op_data.start_y+data.dy,
                        );
                        ctx.update_drop_preview(
                            window,
                            op_data.pointer_x + data.dx,
                            op_data.pointer_y + data.dy,
                            op_data.from_pane,
                        );
                    }
                },
                .column_resize => |op_data| {
                    if (op_data.seat == seat) {
                        window.set_column_mfact(op_data.layout, op_data.plan.mfact(op_data.start_mfact, data.dx, data.dy));
                    }
                },
                .pane_ratio => |op_data| {
                    // The band follows the pointer: the share of the first
                    // side of the split, within the limits (HW15). Refer to
                    // split_tree.ratio_at.
                    if (op_data.seat == seat) {
                        const output = window.output orelse return;
                        const along = op_data.layout == .horizontal;
                        const pointer = if (along) op_data.pointer_x + data.dx - output.exclusive_x() else op_data.pointer_y + data.dy - output.exclusive_y();
                        const pos = pointer - (if (along) op_data.box.x else op_data.box.y);
                        const size = if (along) op_data.box.w else op_data.box.h;
                        op_data.host.set_ratio(op_data.split_id, split_tree.ratio_at(pos, size, split_tree.split_width, split_tree.min_size));
                    }
                },
                .resize => |op_data| {
                    if (op_data.seat == seat) {
                        // The limits of a resize by the user. Refer to
                        // border_resize.zig.
                        const new_width =
                            if (op_data.direction.horizontal) |direction|
                                window.user_size(.horizontal, op_data.start_width, switch (direction) {
                                    .forward => data.dx,
                                    .reverse => -data.dx,
                                })
                            else null;
                        const new_height =
                            if (op_data.direction.vertical) |direction|
                                window.user_size(.vertical, op_data.start_height, switch (direction) {
                                    .forward => data.dy,
                                    .reverse => -data.dy,
                                })
                            else null;

                        // The left or the top edge moves, and the opposite
                        // edge stays: also at a limit of the size.
                        const new_x =
                            if (op_data.direction.horizontal) |direction|
                                switch (direction) {
                                    .forward => null,
                                    .reverse => op_data.start_x + op_data.start_width - new_width.?,
                                }
                            else null;
                        const new_y =
                            if (op_data.direction.vertical) |direction|
                                switch (direction) {
                                    .forward => null,
                                    .reverse => op_data.start_y + op_data.start_height - new_height.?,
                                }
                            else null;
                        window.move(new_x, new_y);
                        window.resize(new_width, new_height);
                    }
                }
            }
        },
        .op_release => {
            log.debug("<{*}> op release", .{ seat });

            // The window of the operation. Refer to pointer_op.zig.
            if (seat.op.window) |window| {
                switch (window.operator) {
                    .none => {},
                    .move => |data| {
                        if (data.seat == seat) {
                            window.prepare_move(.stop);
                            // A floating window at an edge of the output
                            // becomes tiled, and one on the tab bar of a host
                            // window of its sandbox becomes a tab of it: the
                            // host window with all its tabs when the move was
                            // of the host window (HW21, HW22).
                            if (!data.tiled) ctx.drop_window(
                                window,
                                data.pointer_x + data.dx,
                                data.pointer_y + data.dy,
                                drag_zig.moves_host(.{ .tab = data.tab, .bar = data.from_bar, .bar_tabs = data.bar_tabs }),
                                data.from_pane,
                            );
                        }
                    },
                    inline .resize, .column_resize => |data| {
                        if (data.seat == seat) {
                            window.prepare_resize(.stop);
                        }
                    },
                    .pane_ratio => |data| {
                        if (data.seat == seat) {
                            window.prepare_band(.stop);
                        }
                    },
                }
            } else {
                log.debug("<{*}> op release without an operation", .{ seat });
            }
        },
        .pointer_enter => |data| {
            log.debug("<{*}> pointer enter: {*}", .{ seat, data.window });

            const rwm_window = data.window orelse return;

            const window: *Window = @ptrCast(
                @alignCast(river.WindowV1.getUserData(rwm_window))
            );

            seat.window_below_pointer = .{
                .window = window,
                .new = true,
            };
        },
        .pointer_leave => {
            log.debug("<{*}> pointer leave", .{ seat });

            seat.window_below_pointer = .{};
        },
        .pointer_position => |data| {
            log.debug("<{*}> pointer position: (x: {}, y: {})", .{ seat, data.x, data.y });

            const new = seat.pointer_position.x != data.x or seat.pointer_position.y != data.y;
            seat.pointer_position = .{
                .x = data.x,
                .y = data.y,
                .new = new,
            };
        },
        .removed => {
            log.debug("<{*}> removed", .{ seat });

            ctx.prepare_remove_seat(seat);

            seat.destroy();
        },
        .shell_surface_interaction => |data| {
            log.debug("<{*}> shell surface interaction: {*}", .{ seat, data.shell_surface });

            const shell_surface: *ShellSurface = @ptrCast(
                @alignCast((data.shell_surface orelse return).getUserData())
            );

            seat.shell_surface_interaction(shell_surface);

        },
        .window_interaction => |data| {
            log.debug("<{*}> window interaction: {*}", .{ seat, data.window });

            const window: *Window = @ptrCast(
                @alignCast(river.WindowV1.getUserData(data.window.?))
            );

            seat.window_interaction(window);
        },
        .wl_seat => |data| {
            log.debug("<{*}> wl_seat: {}", .{ seat, data.name });

            const wl_seat = ctx.wl_registry.bind(data.name, wl.Seat, 7) catch return;
            seat.wl_seat = wl_seat;
            wl_seat.setListener(*Self, wl_seat_listener, seat);
        },
    }
}


fn rwm_layer_shell_seat_listener(rwm_layer_shell_seat: *river.LayerShellSeatV1, event: river.LayerShellSeatV1.Event, seat: *Self) void {
    std.debug.assert(rwm_layer_shell_seat == seat.rwm_layer_shell_seat);

    switch (event) {
        .focus_exclusive => {
            log.debug("<{*}> focus exclusive", .{ seat });

            seat.focus_exclusive = true;
        },
        .focus_non_exclusive => {
            log.debug("<{*}> focus non exclusive", .{ seat });
        },
        .focus_none => {
            log.debug("<{*}> focus none", .{ seat });

            seat.focus_exclusive = false;
        }
    }
}


fn rwm_xkb_binding_seat_listener(rwm_xkb_binding_seat: *river.XkbBindingsSeatV1, event: river.XkbBindingsSeatV1.Event, seat: *Self) void {
    std.debug.assert(rwm_xkb_binding_seat == seat.rwm_xkb_binding_seat);

    switch (event) {
        .ate_unbound_key => {
            log.debug("<{*}> ate_unbound_key", .{ seat });

            std.debug.assert(seat.chorded.state == .enabled);

            switch (seat.chorded.quit_mode) {
                .once_pressed, .once_unbound_pressed => seat.chorded.state = .exiting,
                .once_bound_pressed => {}
            }
        },
        .modifiers_update => |data| {
            log.debug("<{*}> modifiers_update: {} -> {}", .{ seat, @as(u32, @bitCast(data.old)), @as(u32, @bitCast(data.new)) });

            if (comptime build_options.overlay_enabled) {
                @import("overlay.zig").modifiers(@bitCast(data.old), @bitCast(data.new));
            }
            if (comptime build_options.bar_enabled) {
                const alt = @as(u32, @bitCast(data.new)) & sandbox_info.alt_modifier != 0;
                if (alt != seat.alt) {
                    seat.alt = alt;
                    tooltip.alt_changed(seat);
                }
            }
        },
    }
}


fn wl_seat_listener(wl_seat: *wl.Seat, event: wl.Seat.Event, seat: *Self) void {
    std.debug.assert(wl_seat == seat.wl_seat);

    switch (event) {
        .name => |data| {
            log.debug("<{*}> name: {s}", .{ seat, data.name });
        },
        .capabilities => |data| {
            log.debug(
                "<{*}> wl_seat {*}, capabilities: (pointer: {}, keyboard: {}, touch: {})",
                .{
                    seat,
                    wl_seat,
                    data.capabilities.pointer,
                    data.capabilities.keyboard,
                    data.capabilities.touch,
                },
            );

            if (seat.wl_pointer) |wl_pointer| {
                wl_pointer.destroy();
                seat.wl_pointer = null;
            }
            if (data.capabilities.pointer) {
                const wl_pointer = wl_seat.getPointer() catch return;
                wl_pointer.setListener(*Self, wl_pointer_listener, seat);
                seat.wl_pointer = wl_pointer;
                seat.cursor_shape_device = ctx.wp_cursor_shape_manager.getPointer(wl_pointer) catch null;
            }
        }
    }
}


fn wl_pointer_listener(wl_pointer: *wl.Pointer, event: wl.Pointer.Event, seat: *Self) void {
    std.debug.assert(wl_pointer == seat.wl_pointer);

    switch (event) {
        .button => |data| {
            log.debug("<{*}> button: {}, state: {s}", .{ seat, data.button, @tagName(data.state) });

            seat.button = @enumFromInt(data.button);

            const pressed = data.state == .pressed;
            const surface = seat.pointer_surface orelse return;

            // The tooltip of the bar, as a layer surface.
            if (comptime build_options.bar_enabled) {
                if (tooltip.pointer_button(surface, seat.button, pressed)) return;
            }

            // A notification. Refer to notify/view.zig.
            if (comptime build_options.tray_enabled) {
                if (@import("notify/view.zig").pointer_button(surface, seat.pointer_surface_x, seat.pointer_surface_y, seat.button, pressed)) return;
            }

            // A middle click on a tab closes the window of the tab (HW24):
            // a middle press on a tab bar starts no move and shows no tab,
            // and the release on the pressed tab closes it in the next
            // manage sequence. Refer to tabs.zig.
            if (comptime build_options.bar_enabled) {
                const hit = seat.tabs_under_pointer(surface);
                const tab: ?*Window = if (hit) |h| h.tab else null;
                if (pressed) {
                    if (hit != null and seat.tab_middle.press(seat.button, tab) == .wait) return;
                } else if (seat.tab_middle.release(seat.button, tab)) |window| {
                    log.debug("<{*}> middle click on the tab of {*}: close it", .{ seat, window });
                    seat.tab_close = window;
                    ctx.manage_dirty(@src());
                    return;
                }
            }

            // The close button of a title bar.
            if (comptime build_options.bar_enabled) {
                if (TitleBar.pointer_button(surface, seat.pointer_surface_x, seat.pointer_surface_y, pressed)) return;
            }

            // A click on the label of a sandbox moves it to the other corner.
            if (comptime build_options.bar_enabled) {
                if (SandboxLabel.pointer_button(surface, pressed)) return;
            }

            // The title bar of a window: a press moves the window in the
            // next manage sequence. The border of a window: a press resizes
            // the window in the next manage sequence. A release before it
            // ends the move or the resize.
            if (!pressed) {
                seat.decoration_move = null;
                seat.decoration_resize = null;
                return;
            }

            // The title of a window in the bar, as its title bar: a drag
            // makes the window floating. A floating window moves at once.
            // While the bar shows the tag and the tabs of a host window
            // (HW12, HW20), the drag moves the host window with all its
            // tabs (HW21): refer to drag.moves_host.
            if (comptime build_options.bar_enabled) {
                var outputs = ctx.outputs.safeIterator(.forward);
                while (outputs.next()) |output| {
                    const window = output.bar.title_window_at(surface, seat.pointer_surface_x, seat.pointer_surface_y) orelse continue;
                    const moves_now = !window.managed_by_layout() and !window.maximize;
                    if (window.fullscreen == .none and (moves_now or ctx.cfg.drag.float_distance != null)) {
                        seat.decoration_move = .{ .window = window, .from_bar = true, .bar_tabs = output.bar.shows_tabs_of(window) };
                        ctx.manage_dirty(@src());
                    }
                    return;
                }
            }

            var it = ctx.windows.safeIterator(.forward);
            while (it.next()) |window| {
                if (!window.owns_decoration(surface)) continue;
                // The band between two panes of a host window (HW15).
                if (window.host) |host| if (host.band_at(surface)) |band| {
                    seat.decoration_band = .{ .window = window, .band = band };
                    ctx.manage_dirty(@src());
                    break;
                };
                // Refer to border_resize.zig.
                if (window.border_edges(surface, seat.pointer_surface_x, seat.pointer_surface_y)) |edges| {
                    if (window.border_resize_edges(edges)) |direction| {
                        seat.decoration_resize = .{ .window = window, .direction = direction };
                        ctx.manage_dirty(@src());
                    }
                    break;
                }
                // A press on a tab of a tab bar acts on the window of the
                // tab. Refer to title_bar.zig.
                const tab: ?*Window = if (comptime build_options.bar_enabled)
                    TitleBar.tab_window_at(surface, seat.pointer_surface_x, seat.pointer_surface_y)
                else null;
                const target = tab orelse window;
                if (decoration_zig.drag_moves(.{
                    .floating = !target.managed_by_layout(),
                    .maximized = target.maximize,
                    .fullscreen = target.fullscreen != .none,
                    .title = window.owns_title_bar(surface),
                    .tiled_moves = ctx.cfg.drag.float_distance != null,
                })) {
                    seat.decoration_move = .{ .window = target, .tab = tab != null };
                    ctx.manage_dirty(@src());
                } else if (tab != null) {
                    // The tab of a window that does not move (fullscreen,
                    // maximized): the press shows the window. Refer to HW9
                    // of FEATURES.md.
                    seat.decoration_press = target;
                    ctx.manage_dirty(@src());
                }
                break;
            }
        },
        .enter => |data| {
            log.debug("<{*}> enter: (surface: {*}, x: {}, y: {})", .{ seat, data.surface, data.surface_x.toInt(), data.surface_y.toInt() });

            if (seat.cursor_shape_device) |cursor_shape_device| {
                cursor_shape_device.setShape(0, .default);
            }

            seat.border_cursor = null;
            seat.pointer_surface = data.surface;
            seat.pointer_surface_x = data.surface_x.toInt();
            seat.pointer_surface_y = data.surface_y.toInt();
            seat.hover_border();
            seat.hover_widget();
            if (comptime build_options.bar_enabled) {
                if (data.surface) |surface| TitleBar.pointer_motion(surface, seat.pointer_surface_x, seat.pointer_surface_y);
            }
            if (comptime build_options.tray_enabled) @import("notify/view.zig").pointer(data.surface);
        },
        .motion => |data| {
            seat.pointer_surface_x = data.surface_x.toInt();
            seat.pointer_surface_y = data.surface_y.toInt();
            seat.hover_border();
            seat.hover_widget();
            if (comptime build_options.bar_enabled) {
                if (seat.pointer_surface) |surface| TitleBar.pointer_motion(surface, seat.pointer_surface_x, seat.pointer_surface_y);
            }
        },
        .leave => {
            if (comptime build_options.bar_enabled) {
                if (seat.pointer_surface) |surface| TitleBar.pointer_leave(surface);
            }
            // A middle press on a tab bar is over. Refer to tabs.zig.
            seat.tab_middle.cancel();
            seat.pointer_surface = null;
            seat.border_cursor = null;
            seat.hover_widget();
            if (comptime build_options.tray_enabled) @import("notify/view.zig").pointer(null);
        },
        .axis => |data| {
            if (data.axis != .vertical_scroll) return;
            if (comptime build_options.bar_enabled) {
                const target = seat.widget_under_pointer() orelse return;
                switch (target.area) {
                    .widget => |w| widgets.scroll(w.side, w.index, data.value.toDouble()),
                    .layout, .sandbox => {},
                    .tray => |ptr| if (comptime build_options.tray_enabled) {
                        const tray = @import("tray.zig");
                        if (tray.find(ptr)) |item| tray.scroll(item, data.value.toDouble());
                    },
                }
            }
        },
        else => {}
    }
}


fn widget_under_pointer(self: *const Self) ?tooltip.Target {
    const surface = self.pointer_surface orelse return null;
    var it = ctx.outputs.safeIterator(.forward);
    while (it.next()) |output| {
        if (output.bar.widget_at(self, surface, self.pointer_surface_x, self.pointer_surface_y)) |target| return target;
    }

    // The name of a sandbox in a title bar, or the label of a sandbox. The
    // tooltip is below the pointer: tooltip.zig reads the position of the
    // pointer when it draws.
    const window =
        TitleBar.sandbox_window_at(surface, self.pointer_surface_x, self.pointer_surface_y)
        orelse SandboxLabel.window_at(surface)
        orelse return null;
    const output = window.output orelse return null;
    return .{
        .bar = &output.bar,
        .area = .{ .sandbox = .{ .window = window, .seat = self } },
        .x = self.pointer_position.x,
        .pointer_x = self.pointer_position.x,
        .pointer_y = self.pointer_position.y,
    };
}


/// The tabs under the pointer on `surface`: the tab bar of a host window
/// (title_bar.zig), or the rows of the panes in the title area of the bar
/// (bar.zig). null: no tabs there. Refer to HW24 of FEATURES.md.
fn tabs_under_pointer(self: *const Self, surface: *wl.Surface) ?Window.Host.TabHit {
    if (TitleBar.tabs_at(surface, self.pointer_surface_x, self.pointer_surface_y)) |hit| return hit;
    var it = ctx.outputs.safeIterator(.forward);
    while (it.next()) |output| {
        if (output.bar.tabs_at(surface, self.pointer_surface_x, self.pointer_surface_y)) |hit| return hit;
    }
    return null;
}


/// The edges that a press on the border under the pointer resizes. null: the
/// pointer is not on a border, or the press does not resize.
fn border_under_pointer(self: *const Self) ?Window.ResizeDirection {
    const surface = self.pointer_surface orelse return null;
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |window| {
        // The band between two panes: a sizing pointer across it (HW15).
        if (window.host) |host| if (host.band_at(surface)) |band| {
            return if (band.layout == .horizontal) .{ .horizontal = .forward, .vertical = null } else .{ .horizontal = null, .vertical = .forward };
        };
        const edges = window.border_edges(surface, self.pointer_surface_x, self.pointer_surface_y) orelse continue;
        return window.border_resize_edges(edges);
    }
    return null;
}


/// The cursor on the border of a window shows the edges that a press
/// resizes. Refer to border_resize.zig.
fn hover_border(self: *Self) void {
    const cursor_shape_device = self.cursor_shape_device orelse return;
    const direction = self.border_under_pointer();
    if (std.meta.eql(direction, self.border_cursor)) return;
    self.border_cursor = direction;
    cursor_shape_device.setShape(0, if (direction) |d| resize_shape(d) else .default);
}


/// The pointer moved, or the bar changed under it: the tooltip and the menu
/// of the layouts follow.
pub fn hover_widget(self: *const Self) void {
    if (comptime build_options.bar_enabled) {
        if (self.pointer_surface) |surface| if (tooltip.is_surface(surface)) {
            return tooltip.pointer(self.pointer_surface_y);
        };
        tooltip.pointer(null);
        @import("bar.zig").hover_tags(self.pointer_surface, self.pointer_surface_x);
        tooltip.hover(self.widget_under_pointer());
        if (comptime build_options.tray_enabled) @import("tray.zig").hover(self.bar_with_tray_under_pointer());
    }
}


/// The bar with the pointer on its tray. Refer to tray/collapse.zig.
fn bar_with_tray_under_pointer(self: *const Self) ?*const anyopaque {
    const surface = self.pointer_surface orelse return null;
    var it = ctx.outputs.safeIterator(.forward);
    while (it.next()) |output| {
        if (output.bar.over_tray(surface, self.pointer_surface_x)) return &output.bar;
    }
    return null;
}


fn to_river_modifiers(modifiers: config.Modifiers) river.SeatV1.Modifiers {
    var mods: river.SeatV1.Modifiers = .{};
    inline for (@typeInfo(config.Modifiers).@"struct".field_names) |name| {
        @field(mods, name) = @field(modifiers, name);
    }
    return mods;
}


// https://codeberg.org/river/river-classic/src/commit/f0908e2d117ede7114fa85c65622b055c565c250/river/command/map.zig#L254
fn keysym_from_name(name: []const u8) ?u32 {
    const n = ctx.gpa.dupeSentinel(u8, name, 0) catch |err| {
        log.err("dupeZ failed while call keysym_from_name: {}", .{ err });
        return null;
    };
    defer ctx.gpa.free(n);

    const keysym = Keysym.fromName(n, .case_insensitive);
    if (keysym == .NoSymbol) {
        log.err("invalid keysym `{s}`", .{ name });
        return null;
    }

    if (@intFromEnum(keysym) == Keysym.XF86Screensaver) {
        if (mem.eql(u8, name, "XF86Screensaver")) {
            //
        } else if (mem.eql(u8, name, "XF86ScreenSaver")) {
            return Keysym.XF86ScreenSaver;
        } else {
            log.err("ambiguous keysym name '{s}'", .{ name });
            return null;
        }
    }

    return @intFromEnum(keysym);
}
