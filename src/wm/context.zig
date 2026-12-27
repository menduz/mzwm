const Self = @This();

const build_options = @import("build_options");
const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;
const fmt = std.fmt;
const mem = std.mem;
const math = std.math;
const heap = std.heap;
const process = std.process;
const log = std.log.scoped(.context);

const wayland = @import("wayland");
const wl = wayland.client.wl;
const wp = wayland.client.wp;
const river = wayland.client.river;
const zwlr = wayland.client.zwlr;
const xdg = wayland.client.xdg;

const posix = @import("posix");
const config = @import("config");

const utils = @import("utils.zig");
const forked = @import("forked.zig");
const types = @import("types.zig");
const drag_zig = @import("lib").window.drag;
const nmaster_zig = @import("lib").layout.nmaster;
const present = @import("lib").present;
const decoration = @import("lib").decoration;
const tabs_zig = @import("lib").tabs;
const activity_wm = @import("activity.zig");
const Seat = @import("seat.zig");
const Output = @import("output.zig");
const Window = @import("window.zig");
const Host = @import("host.zig");
const KeyRepeat = @import("key_repeat.zig");
const ShellSurface = @import("shell_surface.zig");

const TimerTask = struct {
    time: Io.Timestamp,
    handler: *const fn(context: *Self) void,

    pub fn compare(context: void, task1: TimerTask, task2: TimerTask) math.Order {
        _ = context;
        return math.order(task1.time.toNanoseconds(), task2.time.toNanoseconds());
    }
};

var ctx: Self = undefined;
var inited: bool = false;
var mode_buffer: [16]u8 = undefined;


gpa: mem.Allocator,
io: Io,
init_env: *const process.Environ,

config_path: []const u8,
cfg: config.Config = undefined,

wl_registry: *wl.Registry,
wl_compositor: *wl.Compositor,
wl_subcompositor: *wl.Subcompositor,
wl_shm: *wl.Shm,
wp_viewporter: *wp.Viewporter,
wp_cursor_shape_manager: *wp.CursorShapeManagerV1,
wp_fractional_scale_manager: *wp.FractionalScaleManagerV1,
wp_single_pixel_buffer_manager: *wp.SinglePixelBufferManagerV1,
rwm: *river.WindowManagerV1,
rwm_xkb_bindings: *river.XkbBindingsV1,
rwm_layer_shell: *river.LayerShellV1,
/// null: the compositor has no wlr-layer-shell. Then the tooltip is a shell
/// surface.
zwlr_layer_shell: ?*zwlr.LayerShellV1,
/// null: the compositor does not give the security contexts of the windows.
/// Refer to sandbox.zig.
rwm_security_context: ?*river.WindowSecurityContextV1,
/// null: the compositor does not give the activity of the windows (the
/// river fork has it). Refer to activity.zig.
rwm_activity: ?*river.WindowActivityV1,
/// null: no activation tokens for the notifications. Refer to activity.zig.
xdg_activation: ?*xdg.ActivationV1,
/// The window that an activation with a token of kwm presents in the next
/// manage sequence (AC3). Refer to `present`.
present_window: ?*Window = null,
rwm_inputs: if (build_options.kwim_enabled) types.RiverInputs else void = if (build_options.kwim_enabled) .{} else {},

// seperate layer between floating and nonfloating
wl_surface: *wl.Surface = undefined,
layer_marker: ShellSurface = undefined,
/// The floating window that the pointer moves, at a drop target. Refer to
/// `update_drop_preview`.
drop_preview: ?struct { window: *Window, target: DropTarget } = null,
/// The place of the window of the drop preview, in the coordinates of the
/// compositor. drop_preview.zig draws it.
drop_placeholder: ?drag_zig.Area = null,
/// The tab bar of a host window under the pointer that moves a window, for
/// a drop of the window as a tab (`update_drop_preview`). Refer to
/// host.zig.
tab_drop: ?struct { host: *Host, pane: *Host.Pane, index: usize } = null,
/// The pane of a host window under the pointer that moves a window, for a
/// drop that splits the pane or joins its tabs (HW18, `update_drop_preview`).
/// The pane is named by its id: it can go during the drag.
pane_drop: ?struct { host: *Host, pane_id: u32, direction: Host.Direction } = null,
/// The host windows: the windows of a cgroup with tabs. Refer to host.zig.
hosts: std.ArrayListUnmanaged(*Host) = .empty,

timer_tasks: std.PriorityQueue(TimerTask, void, TimerTask.compare) = .empty,

seats: wl.list.Head(Seat, .link) = undefined,
current_seat: ?*Seat = null,

outputs: wl.list.Head(Output, .link) = undefined,
current_output: ?*Output = null,

window_to_lift: ?*Window = null,
windows: wl.list.Head(Window, .link) = undefined,
focus_stack: wl.list.Head(Window, .flink) = undefined,

key_repeat: ?KeyRepeat,

bar_status_fd: ?posix.fd_t = null,

terminal_windows: std.AutoHashMap(i32, *Window) = undefined,
output_states: std.StringHashMap(*Output.State) = undefined,

mode: []const u8,
running: bool = true,
any_inputs_plugged: bool = false,
env: process.Environ.Map = undefined,
startup_processes: std.ArrayList(process.Child) = .empty,
quit_hook: ?struct {
    pid: i32,
    exit_session: bool,
} = null,


pub inline fn check_init() void {
    if (!inited) @panic("context has not been initialized yet");
}


pub fn init(
    gpa: mem.Allocator,
    io: Io,
    init_env: *const process.Environ,
    config_path: []const u8,
    wl_registry: *wl.Registry,
    wl_compositor: *wl.Compositor,
    wl_subcompositor: *wl.Subcompositor,
    wl_shm: *wl.Shm,
    wp_viewporter: *wp.Viewporter,
    wp_cursor_shape_manager: *wp.CursorShapeManagerV1,
    wp_fractional_scale_manager: *wp.FractionalScaleManagerV1,
    wp_single_pixel_buffer_manager: *wp.SinglePixelBufferManagerV1,
    rwm: *river.WindowManagerV1,
    rwm_xkb_bindings: *river.XkbBindingsV1,
    rwm_layer_shell: *river.LayerShellV1,
    zwlr_layer_shell: ?*zwlr.LayerShellV1,
    rwm_security_context: ?*river.WindowSecurityContextV1,
    rwm_activity: ?*river.WindowActivityV1,
    xdg_activation: ?*xdg.ActivationV1,
    rwm_inputs: types.RiverInputs,
) !void {
    // initialize once
    if (inited) return;

    if (comptime build_options.bar_enabled) {
        _ = @import("fcft").init(.auto, false, .err);
    }

    log.info("init context", .{});

    ctx = .{
        .gpa = gpa,
        .io = io,
        .init_env = init_env,
        .config_path = config_path,
        .wl_registry = wl_registry,
        .wl_compositor = wl_compositor,
        .wl_subcompositor = wl_subcompositor,
        .wl_shm = wl_shm,
        .wp_viewporter = wp_viewporter,
        .wp_cursor_shape_manager = wp_cursor_shape_manager,
        .wp_fractional_scale_manager = wp_fractional_scale_manager,
        .wp_single_pixel_buffer_manager = wp_single_pixel_buffer_manager,
        .rwm = rwm,
        .rwm_xkb_bindings = rwm_xkb_bindings,
        .rwm_layer_shell = rwm_layer_shell,
        .zwlr_layer_shell = zwlr_layer_shell,
        .rwm_security_context = rwm_security_context,
        .rwm_activity = rwm_activity,
        .xdg_activation = xdg_activation,
        .key_repeat = @as(KeyRepeat, undefined),
        .terminal_windows = .init(gpa),
        .output_states = .init(gpa),
        .mode = fmt.bufPrint(&mode_buffer, "{s}", .{ config.default_mode }) catch return error.ModeNameTooLong,
    };

    const wl_surface = try wl_compositor.createSurface();
    errdefer wl_surface.destroy();
    const wl_region = try wl_compositor.createRegion();
    defer wl_region.destroy();
    wl_surface.setInputRegion(wl_region);
    wl_surface.setOpaqueRegion(null);
    try ctx.layer_marker.init(wl_surface, .layer_marker);
    ctx.wl_surface = wl_surface;
    wl_surface.commit();

    ctx.seats.init();
    ctx.outputs.init();
    ctx.windows.init();
    ctx.focus_stack.init();
    ctx.key_repeat.?.init() catch {
        ctx.key_repeat = null;
    };

    ctx.load_config();
    ctx.init_env_map();
    // The test hooks of the sandbox reading. Refer to sandbox.zig.
    @import("sandbox.zig").test_hooks(
        ctx.env.get("KWM_TEST_SANDBOX_PROC"),
        if (ctx.env.get("KWM_TEST_SANDBOX_CONFIG")) |path| (ctx.gpa.dupeSentinel(u8, path, 0) catch null) else null,
    );
    ctx.run_startup_cmds();
    @import("theme.zig").init();

    if (comptime build_options.bar_enabled) {
        @import("widgets.zig").init();
    }
    if (comptime build_options.tray_enabled) {
        if (ctx.cfg.bar.tray != null) @import("tray.zig").init();
    }

    rwm.setListener(*Self, rwm_listener, &ctx);
    if (rwm_security_context) |object| {
        object.setListener(*Self, rwm_security_context_listener, &ctx);
    }
    if (rwm_activity) |object| {
        object.setListener(*Self, activity_wm.listener, &ctx);
    }
    if (comptime build_options.kwim_enabled) {
        ctx.rwm_inputs = rwm_inputs;

        if (ctx.rwm_inputs.input_manager) |input_manager| {
            input_manager.setListener(*Self, rwm_input_manager_listener, &ctx);
        }
        if (ctx.rwm_inputs.libinput_config) |libinput_config| {
            libinput_config.setListener(*Self, rwm_libinput_config_listener, &ctx);
        }
        if (ctx.rwm_inputs.xkb_config) |xkb_config| {
            xkb_config.setListener(*Self, rwm_xkb_config_listener, &ctx);
        }
    }

    inited = true;
}


pub fn deinit() void {
    std.debug.assert(inited);
    defer inited = false;

    log.info("deinit context", .{});

    if (comptime build_options.tray_enabled) {
        @import("tray.zig").deinit();
        @import("notify.zig").deinit();
    }

    @import("theme.zig").deinit();

    if (comptime build_options.overlay_enabled) {
        @import("overlay.zig").deinit();
    }

    if (comptime build_options.bar_enabled) {
        @import("tooltip.zig").deinit();
        @import("widgets.zig").deinit();
        @import("fcft").fini();
    }

    ctx.wl_registry.destroy();
    ctx.wl_compositor.destroy();
    ctx.wl_subcompositor.destroy();
    ctx.wl_shm.destroy();
    ctx.wp_viewporter.destroy();
    ctx.wp_cursor_shape_manager.destroy();
    ctx.wp_fractional_scale_manager.destroy();
    ctx.wp_single_pixel_buffer_manager.destroy();
    ctx.rwm.destroy();
    ctx.rwm_xkb_bindings.destroy();
    ctx.rwm_layer_shell.destroy();
    if (ctx.zwlr_layer_shell) |zwlr_layer_shell| zwlr_layer_shell.destroy();
    if (ctx.rwm_security_context) |object| object.destroy();
    if (ctx.rwm_activity) |object| object.destroy();
    if (ctx.xdg_activation) |object| object.destroy();
    @import("drop_preview.zig").deinit();
    ctx.layer_marker.deinit();
    ctx.wl_surface.destroy();
    if (comptime build_options.kwim_enabled) {
        ctx.rwm_inputs.destroy();
    }

    ctx.timer_tasks.deinit(ctx.gpa);

    // first destroy windows for it's destroy function may depends on others
    {
        var it = ctx.windows.safeIterator(.forward);
        while (it.next()) |window| {
            window.destroy();
        }
        ctx.windows.init();
        ctx.focus_stack.init();
    }
    // The windows left their host windows.
    std.debug.assert(ctx.hosts.items.len == 0);
    ctx.hosts.deinit(ctx.gpa);

    {
        var it = ctx.seats.safeIterator(.forward);
        while (it.next()) |seat| {
            seat.destroy();
        }
        ctx.seats.init();
    }
    ctx.current_seat = null;

    {
        var it = ctx.outputs.safeIterator(.forward);
        while (it.next()) |output| {
            output.destroy();
        }
        ctx.outputs.init();
    }
    ctx.current_output = null;

    if (ctx.key_repeat) |*key_repeat| key_repeat.deinit();

    if (ctx.is_listening_status()) {
        ctx.stop_listening_status();
    }

    ctx.terminal_windows.deinit();

    {
        var it = ctx.output_states.iterator();
        while (it.next()) |kv| {
            ctx.gpa.free(kv.key_ptr.*);
            ctx.gpa.destroy(kv.value_ptr.*);
        }
    }
    ctx.output_states.deinit();

    ctx.env.deinit();

    ctx.kill_startup_process();
    ctx.startup_processes.deinit(ctx.gpa);

    config.free(ctx.gpa, ctx.cfg);
}


pub inline fn get() *Self {
    return &ctx;
}


/// The color of the desktop changed: the configuration or the GTK theme.
/// Fill the backgrounds again.
pub fn desktop_color_changed(self: *Self) void {
    if (comptime !build_options.background_enabled) return;
    var it = self.outputs.safeIterator(.forward);
    while (it.next()) |output| output.background.damage();
}


/// The GTK theme gave new colors to the bar. Refer to bar_colors.zig.
pub fn bar_colors_changed(self: *Self) void {
    if (comptime !build_options.bar_enabled) return;
    var it = self.outputs.safeIterator(.forward);
    while (it.next()) |output| output.bar.damage(.all);
}


/// The color of the desktop, as 0xRRGGBBAA. null: kwm does not fill the
/// desktop. Refer to desktop.zig.
pub fn desktop_color(self: *Self) ?u32 {
    const theme = @import("theme.zig");
    return @import("lib").theme.desktop.color(self.cfg.background, theme.desktop_color());
}


/// Ask river for a manage sequence. The log names the caller: each manage
/// sequence arranges all windows, thus a caller that asks often costs.
pub fn manage_dirty(self: *Self, src: std.builtin.SourceLocation) void {
    log.debug("manage dirty: {s}:{}", .{ src.file, src.line });
    self.rwm.manageDirty();
}


pub fn run_later(self: *Self, delay: Io.Duration, handler: *const fn(*Self) void) void {
    log.debug("run {*} {}ms later", .{ handler, delay.toMilliseconds() });

    const now = Io.Timestamp.now(self.io, .awake);
    const time = now.addDuration(delay);
    self.timer_tasks.push(self.gpa, .{ .time = time, .handler = handler }) catch |err| {
        log.err("push failed: {}", .{ err });
        return;
    };
}


pub fn run_timer_tasks(self: *Self) void {
    log.debug("run timer tasks", .{});

    while (self.timer_tasks.peek()) |*task| {
        const now = std.Io.Timestamp.now(self.io, .awake);
        if (now.toMilliseconds() >= task.time.toMilliseconds()) {
            log.debug("run {*}", .{ task.handler });
            task.handler(self);
        } else break;
        _ = self.timer_tasks.pop();
    }
}


pub fn reload_config(self: *Self) void {
    log.debug("reloading config", .{});

    const mask = config.reload(
        .{ .gpa = self.gpa, .io = self.io, .env = &self.env },
        &self.cfg,
        self.config_path
    ) catch |err| {
        log.err("reload configuration failed: {}", .{ err });
        return;
    };

    log.debug("mask: {any}", .{ mask });

    if (mask.env) {
        self.env.deinit();
        self.init_env_map();
    }

    // if (mask.startup_cmds) {
    //     self.kill_startup_process();
    //     self.run_startup_cmds();
    // }

    if (mask.xcursor_theme or mask.bindings) {
        var it = self.seats.safeIterator(.forward);
        while (it.next()) |seat| {
            if (mask.xcursor_theme) {
                seat.refresh_xursor_theme();
            }
            if (mask.bindings) {
                seat.clear_bindings();
                seat.create_bindings();
                seat.mode = null;
            }
        }
    }

    if (mask.window_rules) {
        var it = self.windows.safeIterator(.forward);
        while (it.next()) |window| {
            window.apply_rules();
        }
    }

    if (mask.output_rules) {
        var it = self.outputs.safeIterator(.forward);
        while (it.next()) |output| {
            output.apply_rules();
        }
    }

    if (mask.background or mask.background_gtk_color) self.desktop_color_changed();

    if (comptime build_options.bar_enabled) {
        if (mask.bar) {
            self.stop_listening_status();
            @import("tooltip.zig").close();
            @import("widgets.zig").reload();
            if (comptime build_options.tray_enabled) @import("tray.zig").reload();

            var it = self.outputs.safeIterator(.forward);
            while (it.next()) |output| {
                if (mask.bar) {
                    output.bar.reload_font();
                }
                output.bar.damage(.all);
            }
        }
    }
}


pub fn start_listening_status(self: *Self) void {
    self.stop_listening_status();

    self.bar_status_fd = if (self.cfg.bar.status) |area|
        switch (area.data) {
            .text => null,
            .stdin => blk: {
                var flags = posix.fcntl(posix.STDIN_FILENO, posix.F.GETFL, 0) catch |err| {
                    log.err("get fd flags failed: {}", .{ err });
                    break :blk null;
                };
                flags |= 1 << @bitOffsetOf(posix.O, "NONBLOCK");

                _ = posix.fcntl(posix.STDIN_FILENO, posix.F.SETFL, flags) catch |err| {
                    log.err("set stdin fd NONBLOCK failed: {}", .{ err });
                    break :blk null;
                };

                break :blk posix.STDIN_FILENO;
            },
            .fifo => |fifo| try_open_fifo(fifo) catch |err| blk: {
                log.warn("open fifo `{s}` failed: {}", .{ fifo, err });
                break :blk null;
            },
        }
        else null;
}


pub fn stop_listening_status(self: *Self) void {
    if (self.cfg.bar.status) |area| {
        switch (area.data) {
            .text => {},
            .stdin => self.bar_status_fd = null,
            .fifo => if (self.bar_status_fd) |fd| {
                log.debug("close fd {}", .{ fd });
                posix.close(fd);
                self.bar_status_fd = null;
            }
        }
    }
}


pub inline fn is_listening_status(self: *Self) bool {
    return self.bar_status_fd != null;
}


pub fn update_bar_status(self: *Self) void {
    if (comptime build_options.bar_enabled) {
        if (self.bar_status_fd) |fd| {
            log.debug("update status", .{});

            const dest_buf = &@import("bar.zig").status_buffer;
            const nbytes = posix.read(fd, dest_buf) catch |err| {
                switch (err) {
                    error.WouldBlock => log.debug("no data in fd {}", .{ fd }),
                    else => log.err("read data from fd {} failed: {}", .{ fd, err }),
                }
                return;
            };

            log.debug("read {} bytes data from fd {}", .{ nbytes, fd });

            if (nbytes > 0) {
                if (nbytes < dest_buf.len) {
                    dest_buf[nbytes] = 0;
                }

                @import("widgets.zig").damage_bars();
            } else {
                self.stop_listening_status();
            }
        } else {
            log.warn("call `update_bar_status` while bar_status_fd is null", .{});
        }
    } else unreachable;
}


pub fn handle_signal(self: *Self, sig: posix.SIG) void {
    switch (sig) {
        .INT, .TERM, .QUIT => self.quit(false),
        .KILL => self.quit(true),
        .CHLD => {
            while (true) {
                const res = posix.waitpid(-1, posix.W.NOHANG) catch |err| {
                    log.warn("wait failed: {}", .{ err });
                    break;
                };
                if (res.pid <= 0) break;
                log.debug("wait pid {}", .{ res.pid });
                if (comptime build_options.tray_enabled) @import("tray/menu.zig").child_exited(res.pid, res.status);

                if (self.quit_hook) |hook| if (res.pid == hook.pid) {
                    self.quit_hook = null;
                    if (res.status == 0) {
                        self.quit(hook.exit_session);
                    }
                };
            }
        },
        else => {}
    }
}


pub fn register_quit_hook(self: *Self, argv: []const []const u8, exit_session: bool) void {
    log.debug("register quit hook", .{});

    if (self.quit_hook == null) {
        const child = self.spawn_child(argv) catch |err| {
            log.err("spawn quit hook failed: {}", .{ err });
            return;
        };
        self.quit_hook = .{
            .pid = child.id orelse {
                log.err("null child id", .{});
                return;
            },
            .exit_session = exit_session
        };
    } else log.warn("repeatly register quit hook", .{});
}


pub fn quit(self: *Self, exit_session: bool) void {
    if (exit_session) {
        log.debug("exit session", .{});

        self.rwm.exitSession();
    } else {
        log.debug("quit kwm", .{});

        self.running = false;
    }
}


pub fn focus(self: *Self, window: *Window, lift: bool) void {
    log.debug("<{*}> focus window: {*}", .{ self, window });

    // The focused tab of a host window shows. Refer to host.zig.
    if (window.host) |host| host.activate(window);

    // The focus goes to a different window: close the tray menu.
    if (self.focused_window() != window) self.dismiss_tray_menu();

    self.set_current_output(window.output);
    if (lift) self.window_to_lift = window;

    if (self.focused_window()) |w| {
        // unmaximize window if focus changed
        if (w != window and w.maximize) {
            w.toggle_maximize(false);
        }
    }

    if (comptime build_options.bar_enabled) {
        if (window.output) |output| {
            output.bar.damage(.tags);
        }
    }

    // The focus ends the activity of the window (AC7).
    activity_wm.event(window, .focus);

    window.flink.remove();
    self.focus_stack.prepend(window);
}


pub fn focused_window(self: *Self) ?*Window {
    if (self.current_output) |output| {
        var it = self.focus_stack.safeIterator(.forward);
        while (it.next()) |window| {
            if (window.is_visible_in(output)) {
                return window;
            }
        }
    }
    return null;
}


/// Of the windows with the app ID `app_id`, the window that had the focus
/// last. Refer to present.zig.
pub fn window_with_app_id(self: *Self, app_id: []const u8) ?*Window {
    var it = self.focus_stack.safeIterator(.forward);
    while (it.next()) |window| {
        if (present.matches(.{
            .app_id = window.app_id,
            .has_output = window.output != null,
            .swallowed = window.swallowed_by != null,
        }, app_id)) return window;
    }
    return null;
}


/// Show and focus `window` in the next manage sequence: an activation with
/// a token of kwm (FEATURES.md AC3, activity.zig).
pub fn present_activated(self: *Self, window: *Window) void {
    self.present_window = window;
    self.manage_dirty(@src());
}


/// Show and focus the window of the request of present_bus.zig, or of an
/// activation with a token of kwm (`present_activated`).
fn present_requested(self: *Self) void {
    const window = if (self.present_window) |w| blk: {
        self.present_window = null;
        break :blk w;
    } else blk: {
        const app_id = present.request.take() orelse return;
        break :blk self.window_with_app_id(app_id) orelse {
            log.info("present {s}: the window is not there", .{ app_id });
            return;
        };
    };
    if (window.swallowed_by != null) return;
    const output = window.output orelse return;
    log.debug("present {*}", .{ window });
    output.set_tag(present.output_tag(output.tag, window.tag, window.sticky));
    self.focus(window, true);
}


/// Focus the next or the previous window of the output (FEATURES.md FO2).
/// With `panes`, the panes of the host window of the focused window come
/// first, and a step into a host window with panes focuses its first pane
/// forward or its last pane backward (HW25, split_tree.pane_step).
pub fn focus_iter(self: *Self, direction: types.Direction, skip: types.WindowIterSkip, panes: bool) void {
    log.debug("focus iter: {s}{s}", .{ @tagName(direction), if (panes) " with panes" else "" });

    if (self.focused_window()) |window| {
        const forward = direction == .forward;
        if (panes) if (window.host) |host| if (host.pane_step(forward)) |next| {
            self.focus(next, true);
            return;
        };

        const wrap_around = !self.cfg.disable_wrap_around_for_scroller or window.output.?.current_layout() != .scroller;

        var win = window;
        while (true) {
            const new_window = switch (direction) {
                inline else => |d| utils.cycle_list(
                    Window,
                    wrap_around,
                    &self.windows.link,
                    &win.link,
                    switch (comptime d) {
                        .forward => .next,
                        .reverse => .prev,
                    },
                ),
            } orelse break;
            defer win = new_window;
            if (new_window == window) {
                // No other window: around the panes of its host window.
                const first = pane_entry(window, panes, forward);
                if (first != window) self.focus(first, true);
                break;
            }
            if (new_window.is_visible_in(window.output.?)) {
                switch (skip) {
                    .none => {},
                    .floating => if (new_window.floating) continue,
                    .nonfloating => if (!new_window.floating) continue,
                }

                self.focus(pane_entry(new_window, panes, forward), true);
                break;
            }
        }
    }
}


/// The window that focus_iter focuses for a step into `window`: with
/// `panes`, the active tab of the first pane of its host window forward, of
/// the last pane backward (HW25); else `window`.
fn pane_entry(window: *Window, panes: bool, forward: bool) *Window {
    if (!panes) return window;
    const host = window.host orelse return window;
    return host.pane_entry(forward) orelse window;
}


pub fn focus_top_in(self: *Self, output: *Output, skip_floating: bool) ?*Window {
    var it = self.focus_stack.safeIterator(.forward);
    while (it.next()) |window| {
        if (window.is_visible_in(output)) {
            if (skip_floating and window.floating) continue;
            return window;
        }
    }
    return null;
}


/// The window that the title area of the bar of `output` shows (BR12): the
/// maximized window, or the one that fills the output, on the shown tags of
/// `output` (of several, the last focused one); else the focused window of
/// the output (`focus_top_in`). Refer to decoration.bar_window.
pub fn bar_window_in(self: *Self, output: *Output) ?*Window {
    var it: VisibleInFocusOrder = .{ .it = self.focus_stack.safeIterator(.forward), .output = output };
    return decoration.bar_window(*Window, &it, Window.holds_bar);
}


/// The windows visible on an output, in the order of the focus stack: the
/// focused window first.
const VisibleInFocusOrder = struct {
    it: wl.list.Head(Window, .flink).SafeIterator(.forward),
    output: *Output,

    pub fn next(self: *VisibleInFocusOrder) ?*Window {
        while (self.it.next()) |window| {
            if (window.is_visible_in(self.output)) return window;
        }
        return null;
    }
};


pub fn focused_before(self: *Self, window: *Window, skip_floating: bool) ?*Window {
    if (window.output) |output| {
        var flink = &window.flink;
        while (flink.next.? != &self.focus_stack.link) {
            defer flink = flink.next.?;
            const w: *Window = @fieldParentPtr("flink", flink.next.?);
            if (w.is_visible_in(output)) {
                if (skip_floating and w.floating) continue;
                return w;
            }
        }
    }
    return null;
}


pub fn focus_output_iter(self: *Self, direction: types.Direction) void {
    log.debug("focus output iter: {s}", .{ @tagName(direction) });

    if (self.current_output) |output| {
        const new_output = switch (direction) {
            inline else => |d| utils.cycle_list(
                Output,
                true,
                &self.outputs.link,
                &output.link,
                switch (comptime d) {
                    .forward => .next,
                    .reverse => .prev,
                },
            ).?
        };
        if (new_output != output) {
            self.set_current_output(new_output);
        }
    }
}


pub fn send_to_output(self: *Self, window: *Window, direction: types.Direction) void {
    log.debug("send {*} to {s} output", .{ window, @tagName(direction) });

    if (window.output) |output| {
        const new_output = switch (direction) {
            inline else => |d| utils.cycle_list(
                Output,
                true,
                &self.outputs.link,
                &output.link,
                switch (comptime d) {
                    .forward => .next,
                    .reverse => .prev,
                },
            ).?
        };
        if (new_output != output) {
            window.set_output(new_output, true);
            switch (window.fullscreen) {
                .output => {
                    window.prepare_fullscreen(new_output);
                },
                else => {}
            }
            window.set_tag(new_output.tag);
        }
    }
}


pub inline fn focus_exclusive(self: *Self) bool {
    return if (self.current_seat) |seat| seat.focus_exclusive else false;
}


pub fn swap(self: *Self, direction: types.Direction) void {
    log.debug("swap window: {s}", .{ @tagName(direction) });

    if (self.focused_window()) |window| {
        if (window.floating) return;
        if (window.fullscreen == .output) return;

        const wrap_around = !self.cfg.disable_wrap_around_for_scroller or window.output.?.current_layout() != .scroller;

        var win = window;
        while (true) {
            const new_window = switch (direction) {
                inline else => |d| utils.cycle_list(
                    Window,
                    wrap_around,
                    &self.windows.link,
                    &win.link,
                    switch (comptime d) {
                        .forward => .next,
                        .reverse => .prev,
                    },
                )
            } orelse break;
            defer win = new_window;
            if (new_window == window) break;
            if (new_window.is_visible_in(window.output.?) and !new_window.floating) {
                window.link.swapWith(&new_window.link);
                self.focus(window, true);
                break;
            }
        }
    }
}


/// The window `window` closes. A master window of a master area with more
/// than one window takes one master window away. Refer to nmaster.zig.
pub fn window_closing(self: *Self, window: *Window) void {
    const output = window.output orelse return;
    if (window.floating or !window.is_visible_in(output)) return;
    // The window gives its place back to the terminal that it swallowed.
    if (window.swallowing != null) return;
    const nmaster: *i32 = switch (output.current_layout()) {
        .tile => |tile| &tile.nmaster,
        .deck => |deck| &deck.nmaster,
        else => return,
    };

    var index: usize = 0;
    var tiled: usize = 0;
    var it = self.windows.safeIterator(.forward);
    while (it.next()) |w| {
        if (!w.is_visible_in(output) or w.floating) continue;
        if (w == window) index = tiled;
        tiled += 1;
    }

    const new = nmaster_zig.after_close(nmaster.*, index, tiled);
    if (new == nmaster.*) return;
    log.debug("{*} closes: nmaster {} -> {}", .{ window, nmaster.*, new });
    nmaster.* = new;
    self.manage_dirty(@src());
}


/// The place of a floating window that the pointer drops: a place in the
/// layout of an output. Refer to drag.zig.
pub const DropTarget = struct {
    output: *Output,
    place: drag_zig.Place,
};


/// The drop target of the floating window `window` with the pointer at
/// (`x`, `y`), in the coordinates of the compositor: the bar or an edge of
/// its output. null: the window stays floating.
pub fn drop_target(self: *Self, window: *Window, x: i32, y: i32) ?DropTarget {
    if (window.managed_by_layout()) return null;
    if (window.maximize or window.fullscreen != .none) return null;
    const output = window.output orelse return null;
    const layout = output.current_layout();
    const master_location: types.LayoutMasterLocation = switch (layout) {
        .tile => |tile| tile.master_location,
        .deck => |deck| deck.master_location,
        else => .left,
    };
    const place = drag_zig.drop_place(x, y, .{
        .x = output.x,
        .y = output.y,
        .width = output.width,
        .height = output.height,
    }, bar_area(output), self.cfg.drag.tile_edge, master_location) orelse return null;
    return .{ .output = output, .place = place };
}


/// The area of the bar of `output`, in the coordinates of the compositor.
/// null: the output shows no bar.
fn bar_area(output: *Output) ?drag_zig.Area {
    if (comptime build_options.bar_enabled) {
        if (output.bar.hidden) return null;
        const height = output.bar.height(true);
        return .{
            .x = output.x,
            .y = switch (ctx.cfg.bar.position) {
                .top => output.y,
                .bottom => output.y + output.height - height,
            },
            .width = output.width,
            .height = height,
        };
    } else return null;
}


/// The number of master windows of the layout of `output`, for a drop. Only
/// the layouts with a master side have master windows here.
fn drop_nmaster(output: *Output) ?*i32 {
    return switch (output.current_layout()) {
        .tile => |tile| &tile.nmaster,
        .deck => |deck| &deck.nmaster,
        else => null,
    };
}


/// Put `window` at the place of `target` in the list of windows, and give
/// the layout its number of master windows after the drop. The window stays
/// floating. Return the number of master windows before the change.
fn place_in_layout(self: *Self, window: *Window, target: DropTarget) ?i32 {
    const output = target.output;
    const nmaster = drop_nmaster(output);
    const old = if (nmaster) |n| n.* else null;

    // The other tiled windows of the output.
    var tiled: usize = 0;
    {
        var it = self.windows.safeIterator(.forward);
        while (it.next()) |w| {
            if (w != window and w.is_visible_in(output) and !w.floating) tiled += 1;
        }
    }

    // The drop starts from the master windows that the layout shows.
    if (nmaster) |n| n.* = nmaster_zig.for_drop(n.*, tiled);

    window.link.remove();
    switch (target.place) {
        .master => {
            self.windows.prepend(window);
            if (nmaster) |n| n.* = nmaster_zig.with_new_master(n.*, tiled);
        },
        .stack => if (nmaster) |n| {
            // After the last master window.
            var link: *wl.list.Link = &self.windows.link;
            var i: i32 = 0;
            var it = self.windows.safeIterator(.forward);
            while (it.next()) |w| {
                if (i >= n.*) break;
                if (!w.is_visible_in(output) or w.floating) continue;
                link = &w.link;
                i += 1;
            }
            link.insert(&window.link);
        } else self.windows.append(window),
    }
    return old;
}


/// The pointer releases a moved window at (`x`, `y`), in the coordinates of
/// the compositor. A floating window at an edge of its output becomes tiled:
/// a master window at the edge of the master area, else the first window of
/// the stack. With `whole_host`, the move was of the host window of the
/// window (its tag, the empty part of its tab bar, or the pointer binding):
/// the host window with all its tabs is tiled, or merges (HW21, HW22 of
/// FEATURES.md). `from_pane` is the pane that a tab left by the drag (0:
/// not a drag of a tab): such a tab can go into a pane, and a drop at the
/// center of that pane gives the window a host window of its own (HW18).
/// Refer to drag.zig and host.zig.
pub fn drop_window(self: *Self, window: *Window, x: i32, y: i32, whole_host: bool, from_pane: u32) void {
    self.clear_drop_preview();
    const host: ?*Host = if (whole_host) window.host else null;

    // On the tab bar of a host window of the same cgroup: the window
    // becomes a tab of it, tiled or floating as that host window; a host
    // window of one pane merges into it with all its tabs. Refer to
    // host.zig.
    if (Host.drop_target(window, x, y)) |target| {
        const floating = if (target.host.active_window()) |active| active.floating else false;
        if (host) |h| {
            if (h.tree.* != .pane) return;
            for (Host.windows_of(h.tree.pane), 0..) |w, i| log.debug("drop {*}: tab {} of {*}", .{ w, target.index + i, target.host });
            h.set_floating(floating);
            h.merge_into(target.host, target.pane, target.index);
        } else {
            log.debug("drop {*}: tab {} of {*}", .{ window, target.index, target.host });
            window.toggle_floating(floating);
            target.host.add_to(target.pane, window, target.index);
        }
        self.focus(window, true);
        self.manage_dirty(@src());
        return;
    }

    // A tab taken out by the drag (`from_pane`), on the client of a pane of
    // such a host window (HW18): at an edge, the window gets a new pane
    // there; at the center, it joins the tabs of the pane. A new pane is
    // never maximized. A window moved by its title bar or by the pointer
    // binding has no target on a pane.
    if (from_pane != 0) if (Host.pane_drop_target(window, x, y, from_pane)) |target| {
        const floating = if (target.host.active_window()) |active| active.floating else false;
        window.toggle_floating(floating);
        window.toggle_maximize(false);
        if (target.direction == .center) {
            log.debug("drop {*}: the tabs of pane {} of {*}", .{ window, target.pane.id, target.host });
            target.host.add_to(target.pane, window, target.pane.tabs.len());
        } else {
            log.debug("drop {*}: a pane at the {s} of pane {} of {*}", .{ window, @tagName(target.direction), target.pane.id, target.host });
            target.host.split_pane(target.pane, target.direction, &.{window}, 0);
        }
        self.focus(window, true);
        self.manage_dirty(@src());
        return;
    };

    const target = self.drop_target(window, x, y) orelse return;
    log.debug("drop {*}: {s}", .{ window, @tagName(target.place) });

    _ = self.place_in_layout(window, target);
    if (host) |h| h.set_floating(false) else window.toggle_floating(false);
    self.focus(window, true);
    self.manage_dirty(@src());
}


/// The pointer moves the floating window `window` to (`x`, `y`). At a drop
/// target, the layout shows the drop (refer to `begin_drop_preview`). On
/// the tab bar of a host window of the same cgroup, a mark shows the gap of
/// the tab; on the client of a pane, an overlay shows the part of the pane
/// that the window gets (HW18). `from_pane`: refer to `drop_window`.
pub fn update_drop_preview(self: *Self, window: *Window, x: i32, y: i32, from_pane: u32) void {
    if (self.cfg.drag.preview == null) return;
    // A moved host window with panes has no place on a tab bar or in a pane
    // (HW22): a tab taken out of such a host window is in a host window of
    // its own while the pointer moves it.
    const one_pane = if (window.host) |h| h.tree.* == .pane else true;
    if (one_pane) if (Host.drop_target(window, x, y)) |tab| {
        if (self.tab_drop) |current| {
            if (current.host == tab.host and current.pane == tab.pane and current.index == tab.index) return;
        }
        if (self.drop_preview != null) {
            self.drop_preview = null;
            self.drop_placeholder = null;
        }
        self.pane_drop = null;
        self.tab_drop = .{ .host = tab.host, .pane = tab.pane, .index = tab.index };
        self.drop_placeholder = tab.pane.active_tab().?.tab_drop_mark(tab.index);
        self.manage_dirty(@src());
        return;
    };
    if (self.tab_drop != null) {
        self.tab_drop = null;
        self.drop_placeholder = null;
        self.manage_dirty(@src());
    }
    // A pane of a host window, for a tab taken out by the drag (HW18): the
    // overlay shows the part of the pane that the window gets.
    if (from_pane != 0) if (Host.pane_drop_target(window, x, y, from_pane)) |pane| {
        if (self.pane_drop) |current| {
            if (current.host == pane.host and current.pane_id == pane.pane.id and current.direction == pane.direction) return;
        }
        if (self.drop_preview != null) {
            self.drop_preview = null;
            self.drop_placeholder = null;
        }
        self.pane_drop = .{ .host = pane.host, .pane_id = pane.pane.id, .direction = pane.direction };
        self.drop_placeholder = .{ .x = pane.part.x, .y = pane.part.y, .width = pane.part.w, .height = pane.part.h };
        self.manage_dirty(@src());
        return;
    };
    if (self.pane_drop != null) {
        self.pane_drop = null;
        self.drop_placeholder = null;
        self.manage_dirty(@src());
    }
    const target = self.drop_target(window, x, y);
    if (self.drop_preview) |current| {
        if (target) |t| {
            if (current.window == window and current.target.output == t.output and current.target.place == t.place) return;
        }
    } else if (target == null) return;

    self.drop_preview = if (target) |t| .{ .window = window, .target = t } else null;
    if (self.drop_preview == null) self.drop_placeholder = null;
    self.manage_dirty(@src());
}


pub fn clear_drop_preview(self: *Self) void {
    if (self.tab_drop != null or self.pane_drop != null) {
        self.tab_drop = null;
        self.pane_drop = null;
        self.drop_placeholder = null;
        self.manage_dirty(@src());
    }
    if (self.drop_preview == null) return;
    self.drop_preview = null;
    self.drop_placeholder = null;
    self.manage_dirty(@src());
}


/// The state that `begin_drop_preview` changes, to restore it.
pub const DropPreviewState = struct {
    window: *Window,
    prev: *wl.list.Link,
    nmaster: ?i32,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
    collapsed: bool,
    collapsed_bottom: bool,
    scroller_x: @FieldType(Window, "scroller_x"),
};


/// Before the layout of `output` arranges the windows: with a drop preview
/// on this output, the dragged window is a tiled window at its place after
/// the drop. Thus the layout gives the other windows their places after the
/// drop, and the place of the dragged window. `end_drop_preview` restores
/// the window. null: no preview on this output.
pub fn begin_drop_preview(self: *Self, output: *Output) ?DropPreviewState {
    const preview = self.drop_preview orelse return null;
    if (preview.target.output != output) return null;
    const window = preview.window;
    if (!window.floating or !window.is_visible_in(output)) return null;

    var state: DropPreviewState = .{
        .window = window,
        .prev = window.link.prev.?,
        .nmaster = null,
        .x = window.x,
        .y = window.y,
        .width = window.width,
        .height = window.height,
        .collapsed = window.collapsed,
        .collapsed_bottom = window.collapsed_bottom,
        .scroller_x = window.scroller_x,
    };
    state.nmaster = self.place_in_layout(window, preview.target);
    window.floating = false;
    return state;
}


/// After the layout of `output` arranged the windows: the place of the
/// dragged window is the placeholder (drop_preview.zig). The window gets
/// back its floating state, its geometry and its place in the list, and the
/// layout its number of master windows.
pub fn end_drop_preview(self: *Self, output: *Output, state: *const DropPreviewState) void {
    const window = state.window;
    self.drop_placeholder = drag_zig.placeholder(.{
        .x = window.x,
        .y = window.y,
        .width = window.width,
        .height = window.height,
    }, output.exclusive_x(), output.exclusive_y(), self.cfg.border.width);

    window.floating = true;
    window.x = state.x;
    window.y = state.y;
    window.width = state.width;
    window.height = state.height;
    window.collapsed = state.collapsed;
    window.collapsed_bottom = state.collapsed_bottom;
    window.scroller_x = state.scroller_x;
    window.link.remove();
    state.prev.insert(&window.link);
    if (state.nmaster) |n| {
        if (drop_nmaster(output)) |nmaster| nmaster.* = n;
    }
}


pub fn attach_window(self: *Self, window: *Window, mode: types.WindowAttachMode) void {
    log.debug("attach {*}: {s}", .{ window, @tagName(mode) });

    switch (mode) {
        .top => self.windows.prepend(window),
        .bottom => self.windows.append(window),
        .stack_top => if (self.current_output) |output| {
            const nmaster = switch (output.current_layout()) {
                .tile => |tile| tile.nmaster,
                .deck => |deck| deck.nmaster,
                else => 0,
            };

            if (nmaster == 0) {
                self.windows.prepend(window);
            } else {
                var link: *wl.list.Link = &self.windows.link;
                defer link.insert(&window.link);

                var i: i32 = 0;
                var it = self.windows.safeIterator(.forward);
                while (it.next()) |w| {
                    if (!w.is_visible_in(output) or w.floating) continue;
                    link = &w.link;
                    i += 1;
                    if (i == nmaster) break;
                }
            }
        } else self.windows.prepend(window), // fallback to prepend if no output
        else => if (self.focused_window()) |focused| {
            switch (mode) {
                .above_focused => focused.link.prev.?.insert(&window.link),
                .below_focused => focused.link.insert(&window.link),
                else => unreachable,
            }
        } else self.windows.prepend(window), // fallback to prepend if no focused
    }
}


pub fn prepare_remove_output(self: *Self, output: *Output) void {
    log.debug("prepare to remove output {*}", .{ output });

    // store output state
    if (self.store_output_state(output)) {
        log.debug("store state of output `{s}`", .{ output.name orelse "unknown" });
    } else |err| log.err("store state of output `{s}` failed: {}", .{ output.name orelse "unknown", err });

    if (output == self.current_output) {
        self.promote_new_output();
    }

    const new_output = self.current_output;
    {
        // Every window of the output remembers it first: the move of a tab
        // of a host window moves all its tabs (HW23), so in the second
        // pass the other tabs are on the new output already.
        var remember = self.windows.iterator(.forward);
        while (remember.next()) |window| {
            if (window.output == output and window.former_output == null) window.set_former_output(output.name);
        }
        var it = self.windows.iterator(.forward);
        while (it.next()) |window| {
            if (window.output == output) window.set_output(new_output, false);
            switch (window.fullscreen) {
                .output => |o| if (o == output) window.prepare_unfullscreen(),
                else => {}
            }
        }
    }
}


pub fn prepare_remove_seat(self: *Self, seat: *Seat) void {
    log.debug("prepare to remove seat {*}", .{ seat });

    if (seat == self.current_seat) {
        self.promote_new_seat();
    }
}


pub fn switch_mode(self: *Self, mode: []const u8) void {
    log.debug("switch mode from {s} to {s}", .{ self.mode, mode });

    self.mode = fmt.bufPrint(&mode_buffer, "{s}", .{ mode }) catch @panic("mode name too lone");

    if (comptime build_options.bar_enabled) {
        var it = self.outputs.safeIterator(.forward);
        while (it.next()) |output| {
            output.bar.damage(.mode);
        }
    }
}


pub fn shift_to_head(self: *Self, window: *Window) void {
    log.debug("shift window {*} to head", .{ window });

    window.link.remove();
    self.windows.prepend(window);
}


pub fn toggle_fullscreen(self: *Self, in_window: bool) void {
    if (self.current_output) |output| {
        if (output.fullscreen_window()) |window| {
            window.prepare_unfullscreen();
            self.focus(window, true);
        } else if (self.focused_window()) |window| {
            switch (window.fullscreen) {
                .none => window.prepare_fullscreen(if (in_window) null else window.output.?),
                .window => if (in_window) window.prepare_unfullscreen()
                    else window.prepare_fullscreen(window.output.?),
                .output => {
                    window.prepare_unfullscreen();
                    self.focus(window, true);
                },
            }
        }
    }
}


pub fn register_terminal(self: *Self, window: *Window) void {
    log.debug("register terminal window {*}(pid: {})", .{ window, window.pid });

    self.terminal_windows.put(window.pid, window) catch |err| {
        log.err("put (key: {}, value: {*}) failed: {}", .{ window.pid, window, err });
        return;
    };
}


pub fn unregister_terminal(self: *Self, window: *Window) void {
    log.debug("unregister terminal window {*}(pid: {})", .{ window, window.pid });

    if (!self.terminal_windows.remove(window.pid)) {
        log.debug("remove pid {} failed, not found", .{ window.pid });
    }
}


pub inline fn find_terminal(self: *Self, pid: i32) ?*Window {
    return self.terminal_windows.get(pid);
}


pub fn set_current_output(self: *Self, output: ?*Output) void {
    log.debug("set current output: {*}", .{ output });

    if (comptime build_options.bar_enabled) {
        if (self.current_output) |o| o.bar.damage(.title);
    }

    if (self.current_output != output) {
        self.current_output = output;
        self.dismiss_tray_menu();

        if (output) |o| {
            if (comptime build_options.bar_enabled) o.bar.damage(.title);

            if (o.rwm_layer_shell_output) |rwm_layer_shell_output| {
                rwm_layer_shell_output.setDefault();
            }
        }
    }
}


/// Close the menu of a tray item, if it shows. Refer to tray/menu.zig.
pub fn dismiss_tray_menu(_: *Self) void {
    if (comptime build_options.tray_enabled) @import("tray/menu.zig").dismiss();
}


pub inline fn set_current_seat(self: *Self, seat: ?*Seat) void {
    log.debug("set current seat: {*}", .{ seat });

    self.current_seat = seat;
}


pub fn spawn_child(self: *Self, argv: []const []const u8) !process.Child {
    if (comptime builtin.mode == .debug) {
        const cmd = try mem.join(self.gpa, " ", argv);
        defer self.gpa.free(cmd);
        log.debug("spawn child process: {s}", .{ cmd });
    }

    return try process.spawn(
        self.io,
        .{
            .argv = argv,
            .environ_map = &self.env,
            .cwd =
                if (
                    switch (self.cfg.working_directory) {
                        .none => null,
                        .home => self.env.get("HOME"),
                        .custom => |dir| dir,
                    }
                ) |path| .{ .path = path }
                else .inherit
        }
    );
}


pub fn spawn(self: *Self, argv: []const []const u8) void {
    if (argv.len == 0) return;

    if (comptime builtin.mode == .debug) {
        const cmd = mem.join(self.gpa, " ", argv) catch unreachable;
        defer self.gpa.free(cmd);
        log.debug("spawn: `{s}`", .{ cmd });
    }

    var arena_allocator: heap.ArenaAllocator = .init(self.gpa);
    defer arena_allocator.deinit();
    const arena = arena_allocator.allocator();

    const argv_buffer = arena.allocSentinel(?[*:0]const u8, argv.len, null) catch |err| {
        log.err("allocSentinel failed: {}", .{ err });
        return;
    };
    for (0..argv.len) |i| argv_buffer[i] = arena.dupeSentinel(u8, argv[i], 0) catch |err| {
        log.err("dupeZ failed: {}", .{ err });
        return;
    };

    const env_block = self.env.createPosixBlock(arena, .{}) catch |err| {
        log.err("createPosixBlock failed: {}", .{ err });
        return;
    };

    const pid1 = posix.fork() catch |err| {
        log.err("fork failed: {}", .{ err });
        return;
    };

    if (pid1 > 0) return;

    _ = posix.setsid() catch unreachable;

    // reset signal mask
    if (
        posix.system.sigprocmask(
            posix.SIG.SETMASK,
            &posix.sigemptyset(),
            null
        ) < 0
    ) unreachable;

    // The two copies of kwm exit with forked.leave, without the exit
    // handlers of kwm (CF7).
    const pid2 = posix.fork() catch |err| forked.fail("fork", err, 1);
    if (pid2 == 0) {
        if (switch (self.cfg.working_directory) {
            .none => null,
            .home => self.env.get("HOME"),
            .custom => |dir| dir,
        }) |dir| {
            posix.chdir(dir) catch |err| forked.fail("chdir", err, 1);
        }

        const err = posix.execve(argv_buffer[0].?, argv_buffer, env_block.slice.ptr);
        forked.fail("execve", err, 127);
    }

    forked.leave(0);
}


pub inline fn spawn_shell(self: *Self, cmd: []const u8) void {
    self.spawn(&[_][]const u8 { "sh", "-c", cmd });
}


inline fn store_output_state(self: *Self, output: *const Output) !void {
    if (output.name) |name| {
        const state = try self.gpa.create(Output.State);
        errdefer self.gpa.destroy(state);
        state.* = output.get_state();
        try self.output_states.put(
            try self.gpa.dupe(u8, name),
            state,
        );
    }
}


fn init_env_map(self: *Self) void {
    self.env = self.init_env.createMap(self.gpa) catch |err| blk: {
        log.warn("create environ map failed: {}", .{ err });
        break :blk .init(self.gpa);
    };

    for (self.cfg.env) |pair| {
        const key, const value = pair;
        ctx.env.put(key, value) catch |err| {
            log.warn("put (key: {s}, value: {s}) to env map failed: {}", .{ key, value, err });
        };
    }

    if (self.cfg.xcursor_theme) |xcursor_theme| blk: {
        ctx.env.put("XCURSOR_THEME", xcursor_theme.name) catch |err| {
            log.warn("put XCURSOR_THEME to `{s}` failed: {}", .{ xcursor_theme.name, err });
        };

        var buffer: [8]u8 = undefined;
        const xcursor_size = fmt.bufPrint(&buffer, "{}", .{ xcursor_theme.size }) catch |err| {
            log.warn("bufPrint failed: {}", .{ err });
            break :blk;
        };
        ctx.env.put("XCURSOR_SIZE", xcursor_size) catch |err| {
            log.warn("put XCURSOR_SIZE to `{}` failed: {}", .{ xcursor_theme.size, err });
        };
    }
}


fn load_config(self: *Self) void {
    log.debug("loading configuration", .{});

    var env: process.Environ.Map = self.init_env.createMap(self.gpa) catch |err| blk: {
        log.warn("create environ map failed: {}", .{ err });
        break :blk .init(self.gpa);
    };
    defer env.deinit();

    self.cfg = config.load(
        .{ .gpa = self.gpa, .io = self.io, .env = &env },
        self.config_path
    ) catch |err| blk: {
        log.err("load configuration failed: {}, fallback to default configuration", .{ err });
        break :blk config.default;
    };
}


fn run_startup_cmds(self: *Self) void {
    self.startup_processes.ensureTotalCapacity(self.gpa, self.cfg.startup_cmds.len) catch |err| {
        log.err("initCapacity for startup_processes failed: {}", .{ err });
        return;
    };
    for (self.cfg.startup_cmds) |argv| {
        const child = self.spawn_child(argv) catch |err| {
            log.err("spawn child failed: {}", .{ err });
            continue;
        };
        ctx.startup_processes.appendBounded(child) catch unreachable;
    }
}


fn kill_startup_process(self: *Self) void {
    for (self.startup_processes.items) |*child| {
        log.debug("kill startup process {}", .{ child.id orelse -1 });
        child.kill(self.io);
    }
    self.startup_processes.clearRetainingCapacity();
}


fn promote_new_output(self: *Self) void {
    log.debug("promote new output", .{});

    const former_output = self.current_output.?;
    const current_output = utils.cycle_list(
        Output,
        true,
        &self.outputs.link,
        &former_output.link,
        .prev,
    );

    self.set_current_output(
        if (current_output == former_output) null
        else current_output
    );
}


fn promote_new_seat(self: *Self) void {
    log.debug("promote new seat", .{});

    const former_seat = self.current_seat.?;
    const current_seat = utils.cycle_list(
        Seat,
        true,
        &self.seats.link,
        &former_seat.link,
        .prev,
    );

    self.set_current_seat(
        if (current_seat == former_seat) null
        else current_seat
    );
}


fn prepare_manage(self: *Self) void {
    log.debug("prepare to manage", .{});

    {
        var it = self.seats.safeIterator(.forward);
        while (it.next()) |seat| {
            seat.manage();
        }
    }

    {
        var it = self.windows.safeIterator(.forward);
        while (it.next()) |window| {
            window.handle_events();
        }
    }

    // The sandbox of a new window, before the layouts: the window can join
    // a host window of its sandbox. Refer to host.zig.
    {
        var it = self.windows.safeIterator(.forward);
        while (it.next()) |window| {
            window.prepare_sandbox();
        }
    }

    // After the actions of the seats: the request of an other program
    // comes last.
    self.present_requested();

    if (self.cfg.single_tagset) single_tagset_blk: {
        const current_output = self.current_output
            orelse break :single_tagset_blk;

        {
            var it = self.outputs.safeIterator(.forward);
            while (it.next()) |output| {
                if (output == current_output) continue;
                if (output.tag & current_output.tag != 0) {
                    output.set_tag(current_output.prev_tag);
                }
            }
        }

        var flag = true;
        var output_it = self.outputs.safeIterator(.forward);
        while (flag) {
            const output = output_it.next() orelse blk: {
                flag = false;
                break :blk current_output;
            };
            var window_it = self.windows.safeIterator(.forward);
            while (window_it.next()) |window| {
                if (window.sticky or window.tag & output.tag != 0) {
                    window.set_output(output, false);
                }
            }
        }
    }
}


fn prepare_render_windows(self: *Self) void {
    const focused = self.focused_window();

    var it = self.windows.safeIterator(.forward);
    while (it.next()) |window| {
        if (!window.is_visible()) {
            // The active tab of another pane of a host window shows in its
            // pane, without the focus; the window of the host window in
            // the layout draws the border (HW14, HW17).
            if (window.shows_as_pane()) {
                window.border_focused = false;
                window.set_border(0, window.border_color(self.cfg.border.color.unfocus));
            } else {
                window.hide();
            }
        } else {
            window.border_focused = !self.focus_exclusive() and window == focused;
            window.set_border(
                // kwm draws the raised border itself, and the flat border of a
                // window with a title bar. Refer to raised_border.zig.
                if (window.fullscreen == .output or !window.uses_river_border()) 0
                else self.cfg.border.width,
                window.border_color(
                    if (window.border_focused)
                        self.cfg.border.color.focus
                    else self.cfg.border.color.unfocus
                ),
            );
        }
    }

    if (focused) |window| {
        // move focus to head of focus_stack
        if (!window.sticky) self.focus(window, false);
    }
}

fn render_windows(self: *Self) void {
    {
        var it = self.windows.safeIterator(.forward);
        while (it.next()) |window| {
            window.render();

            if (!window.layer_managed) {
                window.layer_managed = true;
                if (window.floating) {
                    window.place(.top);
                } else {
                    window.place(.{
                        .below = self.layer_marker.rwm_shell_surface_node,
                    });
                }
            }
        }
    }

    if (self.window_to_lift) |window| {
        self.window_to_lift = null;
        // A host window is one window in the stacking order (HW17): all
        // its tabs and panes go up together, the lifted window last, so no
        // other window comes between its panes. Refer to tabs.raise_order.
        const list: []*Window = if (window.host) |host| host.all_windows(self.gpa) catch &.{} else &.{};
        defer if (list.len > 0) self.gpa.free(list);
        if (mem.indexOfScalar(*Window, list, window)) |index| {
            tabs_zig.raise_order(*Window, list, index);
            for (list) |w| self.place_up(w, window.floating);
        } else {
            self.place_up(window, window.floating);
        }
    }
}


/// Put `window` on top of the floating windows (`floating`), or on top of
/// the tiled windows, below the layer marker.
fn place_up(self: *Self, window: *Window, floating: bool) void {
    if (floating) {
        window.place(.top);
    } else {
        window.place(.{
            .below = self.layer_marker.rwm_shell_surface_node,
        });
    }
}


/// The security context of the client of a window. river sends it after the
/// window event, before the next manage_start. Refer to sandbox.zig.
fn rwm_security_context_listener(
    _: *river.WindowSecurityContextV1,
    event: river.WindowSecurityContextV1.Event,
    _: *Self,
) void {
    switch (event) {
        .security_context => |data| {
            const rwm_window = data.window orelse return;
            const window_data = rwm_window.getUserData() orelse return;
            const window: *Window = @ptrCast(@alignCast(window_data));
            window.set_security_context(.{
                .engine = if (data.sandbox_engine) |s| mem.span(s) else null,
                .app_id = if (data.app_id) |s| mem.span(s) else null,
                .instance_id = if (data.instance_id) |s| mem.span(s) else null,
            });
        },
    }
}


fn rwm_listener(rwm: *river.WindowManagerV1, event: river.WindowManagerV1.Event, context: *Self) void {
    std.debug.assert(rwm == context.rwm);

    const cache = struct {
        pub var mode: [16] u8 = undefined;
    };

    switch (event) {
        .finished => {
            log.debug("window manager finished", .{});

            context.running = false;
        },
        .unavailable => {
            log.err("another window manager is already running", .{});

            context.running = false;
        },
        .manage_start => {
            log.debug("manage start", .{});

            context.prepare_manage();

            {
                var it = context.outputs.safeIterator(.forward);
                while (it.next()) |output| {
                    if (output.fullscreen_window() != null) {
                        continue;
                    }
                    output.manage();
                }
            }

            // The panes of the host windows divide their places (HW15).
            // Refer to host.zig.
            for (context.hosts.items) |host| host.layout_panes();

            {
                var it = context.windows.safeIterator(.forward);
                while (it.next()) |window| {
                    window.manage();
                }
            }

            {
                var it = context.seats.iterator(.forward);
                while (it.next()) |seat| {
                    seat.try_focus();
                }
            }

            rwm.manageFinish();
        },
        .render_start => {
            log.debug("render start", .{});

            context.prepare_render_windows();
            context.render_windows();

            if (comptime build_options.background_enabled) {
                var it = context.outputs.safeIterator(.forward);
                while (it.next()) |output| {
                    output.background.render();
                }
            }

            if (comptime build_options.bar_enabled) {
                var it = context.outputs.safeIterator(.forward);
                while (it.next()) |output| {
                    output.bar.render();
                }

                @import("tooltip.zig").render();
            }

            if (comptime build_options.tray_enabled) {
                @import("notify/view.zig").render();
            }

            if (comptime build_options.overlay_enabled) {
                @import("overlay.zig").render();
            }

            @import("drop_preview.zig").render();

            rwm.renderFinish();
        },
        .window => |data| {
            log.debug("new window {*}", .{ data.id });

            const window = Window.create(data.id, context.current_output) catch |err| {
                log.err("create window failed: {}", .{ err });
                return;
            };

            context.attach_window(
                window,
                context.cfg.default_attach_mode.getter.get(
                    if (context.current_output) |output| output.current_layout()
                    else context.cfg.default_layout,
                ),
            );
            context.focus(window, true);
        },
        .output => |data| {
            log.debug("new output {*}", .{ data.id });

            const rwm_layer_shell_output = context.rwm_layer_shell.getOutput(data.id) catch null;
            const output = Output.create(data.id, rwm_layer_shell_output) catch |err| {
                log.err("create output failed: {}", .{ err });
                return;
            };
            context.outputs.append(output);

            {
                var it = context.windows.safeIterator(.forward);
                while (it.next()) |window| {
                    if (window.output == null) {
                        window.set_output(output, false);
                    }
                }
            }

            if (context.current_output == null) {
                context.set_current_output(output);
            }
        },
        .seat => |data| {
            log.debug("new seat {*}", .{ data.id });

            const seat = Seat.create(data.id) catch |err| {
                log.err("create seat failed: {}", .{ err });
                return;
            };
            context.seats.append(seat);

            if (context.current_seat == null) {
                context.set_current_seat(seat);
            }
        },
        .session_locked => {
            log.debug("session locked", .{});

            _ = fmt.bufPrintSentinel(&cache.mode, "{s}", .{ context.mode }, 0) catch unreachable;
            context.switch_mode(config.lock_mode);

            // No notification text on the lock screen (doc/dunst.md, 4.6).
            if (comptime build_options.tray_enabled) @import("notify.zig").set_locked(true);
        },
        .session_unlocked => {
            log.debug("session unlocked", .{});

            context.switch_mode(mem.span(@as([*:0]const u8, @ptrCast(&cache.mode))));

            if (comptime build_options.tray_enabled) @import("notify.zig").set_locked(false);
        }
    }
}


fn trigger_hotplug(self: *Self) void {
    log.debug("trigger hotplug", .{});

    if (!self.any_inputs_plugged) {
        self.any_inputs_plugged = true;
        self.run_later(.fromMilliseconds(100), hotplug_inputs);
    }
}


fn hotplug_inputs(self: *Self) void {
    if (self.any_inputs_plugged) {
        self.any_inputs_plugged = false;

        log.debug("hotplug inputs", .{});
        self.spawn(&.{ "kwim" });
    }
}


fn rwm_input_manager_listener(rwm_input_manager: *river.InputManagerV1, event: river.InputManagerV1.Event, context: *Self) void {
    std.debug.assert(rwm_input_manager == context.rwm_inputs.input_manager);

    switch (event) {
        .input_device => |data| {
            log.debug("new input_device {*}", .{ data.id });

            context.trigger_hotplug();

            // delay destroy `input_device` object
            // if `input_device` destroy right now, at the same time
            // `libinput_device` event or `xkb_keyboard` event came in next flush,
            // then the crash will occur. Because `libinput_device` and `xkb_keyboard` are all
            // depend on the reference of `input_device` object.
            data.id.setListener(*Self, rwm_input_device_listener, context);
        },
        .finished => {
            log.debug("{*} finished", .{ rwm_input_manager });

            rwm_input_manager.destroy();
        }
    }
}


fn rwm_libinput_config_listener(rwm_libinput_config: *river.LibinputConfigV1, event: river.LibinputConfigV1.Event, context: *Self) void {
    std.debug.assert(rwm_libinput_config == context.rwm_inputs.libinput_config);

    switch (event) {
        .libinput_device => |data| {
            log.debug("new libinput_device {*}", .{ data.id });

            context.trigger_hotplug();
            data.id.destroy();
        },
        .finished => {
            log.debug("{*} finished", .{ rwm_libinput_config });

            rwm_libinput_config.destroy();
        }
    }
}


fn rwm_xkb_config_listener(rwm_xkb_config: *river.XkbConfigV1, event: river.XkbConfigV1.Event, context: *Self) void {
    std.debug.assert(rwm_xkb_config == context.rwm_inputs.xkb_config);

    switch (event) {
        .xkb_keyboard => |data| {
            log.debug("new xkb_keyboard {*}", .{ data.id });

            context.trigger_hotplug();
            data.id.destroy();

        },
        .finished => {
            log.debug("{*} finished", .{ rwm_xkb_config });

            rwm_xkb_config.destroy();
        }
    }
}


fn rwm_input_device_listener(rwm_input_device: *river.InputDeviceV1, event: river.InputDeviceV1.Event, _: *Self) void {
    switch (event) {
        .removed => {
            log.debug("<{*}> removed", .{ rwm_input_device });

            rwm_input_device.destroy();
        },
        else => {}
    }
}


fn try_open_fifo(path: []const u8) !posix.fd_t {
    var expanded_path = try utils.expand_env_str(
        .{ .gpa = ctx.gpa, .env = &ctx.env },
        path
    );
    defer expanded_path.deinit(ctx.gpa);

    log.debug("try to open fifo file `{s}`", .{ expanded_path.items });

    const fd = try posix.open(
        expanded_path.items,
        .{ .ACCMODE = .RDWR, .NONBLOCK = true, .CLOEXEC = true },
        0
    );
    errdefer posix.close(fd);

    const file: Io.File = .{ .handle = fd, .flags = .{ .nonblocking = true } };
    const stat = try file.stat(ctx.io);

    if (stat.kind != .named_pipe) return error.NotFifo;

    return fd;
}
