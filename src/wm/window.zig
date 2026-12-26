const Self = @This();

const build_options = @import("build_options");
const std = @import("std");
const mem = std.mem;
const log = std.log.scoped(.window);

const posix = @import("posix");
const wayland = @import("wayland");
const wl = wayland.client.wl;
const river = wayland.client.river;

const config = @import("config");

const utils = @import("utils.zig");
const types = @import("types.zig");
const Seat = @import("seat.zig");
const Output = @import("output.zig");
const Layout = @import("layout.zig");
const Context = @import("context.zig");
const CustomBorder = @import("decoration/custom_border.zig");
const RaisedBorder = @import("decoration/raised_border.zig");
const child_zig = @import("lib").window.child;
const floating_zig = @import("lib").window.floating;
const maximize_zig = @import("lib").window.maximize;
const MaximizeState = maximize_zig.State;
const theme = @import("theme.zig");
const sandbox = @import("sandbox.zig");
const SandboxLabel = if (build_options.bar_enabled) @import("decoration/sandbox_label.zig") else void;
const TitleBar = if (build_options.bar_enabled) @import("decoration/title_bar.zig") else void;
const decoration_zig = @import("lib").decoration;
const drag_zig = @import("lib").window.drag;
const border_resize = @import("lib").window.border_resize;
const force_close = @import("lib").window.force_close;
pub const Host = @import("host.zig");
const tabs_zig = @import("lib").tabs;
const activity_zig = @import("lib").activity;
const tab_bar = @import("lib").tabs.tab_bar;
const split_tree = @import("lib").tabs.split_tree;

pub const Decoration = enum {
    csd,
    ssd,
};

pub const Edge = enum {
    top,
    bottom,
    left,
    right,
};
pub const ResizeDirection = border_resize.Edges;

const MoveState = union(enum) {
    const Data = struct {
        seat: *Seat,
        /// A press on the title of the window in the bar.
        from_bar: bool = false,
        /// A press on a tab of the tab bar (not on the tag, nor on the empty
        /// part): the tab goes along the tab bar first; or on a tab in the
        /// bar (HW12): the tab leaves at the distance. Refer to host.zig.
        tab: bool = false,
        /// The title area of the bar showed the tag and the tabs of the
        /// host window (HW12): a move from the tag or the empty part is of
        /// the host window (HW21). Refer to drag.moves_host.
        bar_tabs: bool = false,
    };

    start: Data,
    stop,
};
const ResizeState = union(enum) {
    const Data = struct {
        seat: *Seat,
        direction: ResizeDirection,
    };

    start: Data,
    stop,
};
/// A drag of the band between two panes of the host window of the window
/// (HW15). Refer to host.zig.
pub const BandState = union(enum) {
    start: struct {
        seat: *Seat,
        band: Host.Tree.Band,
    },
    stop,
};

const Event = union(enum) {
    init,
    fullscreen: ?*Output,
    unfullscreen,
    maximize: bool,
    move: MoveState,
    resize: ResizeState,
    band: BandState,
};

const ctx = Context.get();


link: wl.list.Link = undefined,
flink: wl.list.Link = undefined,

rwm_window: *river.WindowV1,
rwm_window_node: *river.NodeV1,

output: ?*Output = null,
former_output: ?[]const u8 = null,

unhandled_events: std.ArrayList(Event) = undefined,

layer_managed: bool = false,
floating_changed: bool = true,
fullscreen: union(enum) {
    none,
    window,
    output: *Output,
} = .none,
maximize: bool = false,
/// The maximized state that the client asks for and knows. Refer to
/// maximize.zig.
maximize_state: MaximizeState = .{},
/// Busy, and activity (FEATURES.md AC6, AC7). Refer to activity.zig.
activity: activity_zig.State = .{},
/// The maximize capability that the client knows. null: kwm did not send the
/// capabilities yet.
maximize_capability: ?bool = null,
floating: bool = false,
sticky: bool = false,
hidden: bool = false,
clip_state: enum {
    unknow,
    normal,
    cliped,
} = .unknow,
geometry_undefined: bool = false,
/// The deck layout shows only the title bar of this window: the window is
/// clipped, and the pointer does not focus it (sloppy_focus). Each manage
/// sequence sets it again. Refer to layout/accordion.zig.
collapsed: bool = false,
/// The collapsed window also shows the border below its title bar: the last
/// window of the deck.
collapsed_bottom: bool = false,
/// kwm hides the contents of the window with a content clip box (a collapsed
/// window with a title bar).
content_hidden: bool = false,

tag: u32 = 1,
pid: i32 = 0,
/// The time of the first close request of the close button, or of the last
/// kill prompt, in milliseconds. Refer to force_close.zig.
close_requested_ms: ?i64 = null,
app_id: ?[]const u8 = null,
title: ?[]const u8 = null,
/// The sandbox of the client, from its cgroup. null: no sandbox. Refer
/// to sandbox.zig. When the cgroup and the security context do not agree,
/// it is the warning label ("!!! <name>").
sandbox_name: ?[]const u8 = null,
/// The tooltip of the warning, when the cgroup and the security context do
/// not agree. null: they agree.
sandbox_warning: ?[]const u8 = null,
/// The sandbox of the cgroup when there is a warning, for the capabilities
/// in the tooltip. null: the host, or no sandbox.
sandbox_cgroup_name: ?[]const u8 = null,
/// The Wayland security context of the client, from river. Refer to
/// sandbox.zig.
security_context: sandbox.Wayland = .unknown,
/// kwm reads the sandbox again in the next manage sequence: the pid or the
/// security context changed. river sends both before that manage sequence.
sandbox_pending: bool = false,
sandbox_color: u32 = sandbox.default_color,
/// The GTK theme of the sandbox. The raised border uses its colors.
sandbox_gtk_theme: ?[]const u8 = null,
/// The GTK theme of the sandbox when the host prefers dark. Refer to
/// `sandbox_theme`.
sandbox_gtk_theme_dark: ?[]const u8 = null,
/// The window shows the label of the sandbox. A window on the host has no
/// label.
sandbox_has_label: bool = false,
/// The client runs on the host: its cgroup is in no sandbox slice (or kwm
/// cannot read it), and it has no security context (sandbox.verify). The
/// window is in a host window of the host (tabs.host_key, HW1), with the
/// tag "host" in its tab bar and no name elsewhere. Refer to `tab_tag`.
sandbox_host: bool = false,
/// The host window of this window: the window of its sandbox, or of the
/// host, in the layout, with a tab for each window of the sandbox in it.
/// null: the window is not in a host window (its own decorations, its
/// sandbox not read yet, or a sandbox warning). Refer to host.zig.
host: ?*Host = null,
/// The place of the pane of the window in its host window, in the
/// exclusive area of the output, when the host window has panes (HW15):
/// the window shows there, outside the layout, and the geometry of the
/// window stays the place of the host window. null: the window shows at
/// its geometry. Refer to host.layout_panes.
pane_rect: ?Host.Rect = null,
/// The pane of the window is in the top row of its host window: its row of
/// tabs is in the title bar of the host window (HW16).
pane_top: bool = true,
/// The label of `sandbox.label`. Refer to sandbox_label.zig.
/// The title bar of a window with server side decorations. Refer to
/// title_bar.zig.
title_bar: if (build_options.bar_enabled) ?TitleBar else void =
    if (build_options.bar_enabled) null else {},
/// The decorations that the client knows. null: kwm did not send them yet.
decoration_sent: ?Decoration = null,
sandbox_label: if (build_options.bar_enabled) ?SandboxLabel else void =
    if (build_options.bar_enabled) null else {},
/// The width that river gives in the last dimensions event.
content_width: i32 = 0,
parent: ?*Self = null,
decoration: ?Decoration = null,
decoration_hint: river.WindowV1.DecorationHint = .no_preference,

is_terminal: bool = false,
swallowing: ?*Self = null,
swallowed_by: ?*Self = null,
disable_swallow: bool = false,
swallowing_border: ?CustomBorder = null,
/// The border of `border.style = .raised`. Refer to raised_border.zig.
raised_border: ?RaisedBorder = null,
/// The raised border uses the colors of the focused window.
border_focused: bool = false,

x: i32 = 0,
y: i32 = 0,
width: i32 = 0,
height: i32 = 0,
min_width: i32 = 1,
min_height: i32 = 1,
/// The last size hints of the client. Refer to border_resize.zig.
size_hint: border_resize.SizeHint = .{},
scroller_mfact: f32 = undefined,
scroller_x: ?union(enum) {
    x: i32,
    center,
} = null,
floating_geometry: ?struct {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
} = null,
operator: union(enum) {
    none,
    move: struct {
        start_x: i32,
        start_y: i32,
        start_width: i32,
        start_height: i32,
        /// The pointer at the start, in the coordinates of the compositor.
        pointer_x: i32,
        pointer_y: i32,
        /// The last move of the pointer from the start.
        dx: i32 = 0,
        dy: i32 = 0,
        /// The window is tiled. It becomes floating after a distance. Refer
        /// to drag.zig.
        tiled: bool,
        /// A drag of the title in the bar: at the first delta that moves
        /// the window, the window goes under the pointer. Refer to
        /// `detach_from_bar`.
        detach: bool = false,
        /// The window was maximized or filled the output at the start.
        full: bool = false,
        /// The press was on a tab of the tab bar, or on a tab in the bar.
        tab: bool = false,
        /// The press was on the title of the window in the bar.
        from_bar: bool = false,
        /// The title area of the bar showed the tag and the tabs of the
        /// host window of the window at the press (HW12): a move from the
        /// tag or the empty part is of the host window with all its tabs
        /// (HW21). Refer to drag.moves_host.
        bar_tabs: bool = false,
        /// The pane that the window leaves by the drag (the press on its
        /// tab): a drop at the center of that pane gives the window a host
        /// window of its own (HW18). 0: none.
        from_pane: u32 = 0,
        seat: *Seat,
    },
    resize: struct {
        start_x: i32,
        start_y: i32,
        start_width: i32,
        start_height: i32,
        direction: ResizeDirection,
        seat: *Seat,
    },
    /// A resize of a tiled window: the `mfact` of the layout changes. Refer
    /// to border_resize.zig.
    column_resize: struct {
        layout: Layout.Type,
        plan: border_resize.Plan,
        start_mfact: f32,
        seat: *Seat,
    },
    /// A drag of the band between two panes: the share of the first side
    /// of the split follows the pointer (HW15). Refer to host.zig.
    pane_ratio: struct {
        host: *Host,
        split_id: u32,
        /// The place of the split, in the exclusive area of the output.
        box: Host.Rect,
        layout: split_tree.Layout,
        /// The pointer at the start, in the coordinates of the compositor.
        pointer_x: i32,
        pointer_y: i32,
        seat: *Seat,
    },
} = .none,


pub fn create(rwm_window: *river.WindowV1, output: ?*Output) !*Self {
    const window = try ctx.gpa.create(Self);
    errdefer ctx.gpa.destroy(window);

    defer log.debug("<{*}> created", .{ window });

    const rwm_window_node = try rwm_window.getNode();
    errdefer rwm_window_node.destroy();

    window.* = .{
        .rwm_window = rwm_window,
        .rwm_window_node = rwm_window_node,
        .unhandled_events = try .initCapacity(ctx.gpa, 2),
        // river sends the security context of a client that has one.
        .security_context = if (ctx.rwm_security_context != null) .none else .unknown,
        .scroller_mfact =
            if (output) |o| o.scroller_mfact()
            else ctx.cfg.layout.scroller.mfact,
    };
    window.link.init();
    window.flink.init();
    if (output) |o| {
        window.set_tag(o.tag);
        window.set_output(o, false);
    }
    try window.unhandled_events.append(ctx.gpa, .init);

    rwm_window.setListener(*Self, rwm_window_listener, window);

    return window;
}


pub fn destroy(self: *Self) void {
    defer log.debug("<{*}> destroyed", .{ self });

    if (ctx.drop_preview) |preview| {
        if (preview.window == self) ctx.clear_drop_preview();
    }

    {
        var it = ctx.seats.safeIterator(.forward);
        while (it.next()) |seat| {
            // The keyboard can be on this window after a drag. Refer to
            // refocus.zig.
            if (seat.decoration_move) |pressed| {
                if (pressed.window == self) seat.decoration_move = null;
            }
            if (seat.decoration_resize) |pressed| {
                if (pressed.window == self) seat.decoration_resize = null;
            }
            if (seat.decoration_press == self) seat.decoration_press = null;
            // A middle click on a tab of this window (HW24).
            if (seat.tab_close == self) seat.tab_close = null;
            seat.tab_middle.forget(self);
            // The operation of this window ends: river runs it until op_end.
            // Refer to pointer_op.zig and FEATURES.md DR7.
            seat.op_cancel(self);

            seat.refocus.window_closed(switch (seat.previous_focused) {
                .window => |window| if (self == window) .this_window else .other_window,
                .none, .output => .none,
            });

            switch (seat.previous_focused) {
                .window => |window| if (self == window) {
                    seat.previous_focused = if (self.output) |output| .{ .output = output } else .none;
                },
                else => {}
            }

            if (seat.window_below_pointer.window == self) {
                seat.window_below_pointer = .{};
            }
        }
    }

    self.set_former_output(null);

    @import("activity.zig").window_gone(self);
    if (ctx.present_window == self) ctx.present_window = null;

    if (self.is_terminal) {
        ctx.unregister_terminal(self);
    }

    // before self.link.remove() below, unswallow moves our links
    if (self.swallowed_by) |swallower| {
        swallower.unswallow();
    }
    self.unswallow();

    // The next tab of the host window shows, with the focus of this one.
    if (self.host) |host| {
        const focused = ctx.focused_window() == self;
        if (host.remove(self)) |next| {
            if (focused) ctx.focus(next, false);
        }
    }

    if (comptime build_options.bar_enabled) {
        if (self.output) |output| output.bar.damage(.tags);
    }

    if (self.raised_border) |*border| {
        border.deinit();
        self.raised_border = null;
    }
    self.remove_sandbox_label();
    self.remove_title_bar();
    self.clear_sandbox();
    self.clear_security_context();

    self.link.remove();
    self.flink.remove();
    self.rwm_window.destroy();
    self.rwm_window_node.destroy();
    self.set_appid(null);
    self.set_title(null);
    self.unhandled_events.deinit(ctx.gpa);

    ctx.gpa.destroy(self);
}


pub fn set_output(self: *Self, output: ?*Output, clear_former: bool) void {
    // The host window goes to the output with all its tabs (HW23).
    if (self.host) |host| return host.set_output(output, clear_former);
    self.set_own_output(output, clear_former);
}


/// The output of this window alone: a window in no host window, or each tab
/// of a host window that goes to an output (host.set_output).
pub fn set_own_output(self: *Self, output: ?*Output, clear_former: bool) void {
    log.debug("<{*}> set output to {*}", .{ self, output });

    if (self.output != output) {
        if (comptime build_options.bar_enabled) {
            if (self.output) |o| o.bar.damage(.tags);
        }

        self.output = output;

        // reset floating_geometry
        // window's output had changed, restore its geometry may cause error
        self.floating_geometry = null;

        if (comptime build_options.bar_enabled) {
            if (self.output) |o| o.bar.damage(.tags);
        }
        self.update_host(.join);
    }

    if (clear_former) self.set_former_output(null);
}


pub fn set_former_output(self: *Self, output: ?[]const u8) void {
    log.debug("<{*}> set former output to `{s}`", .{ self, output orelse "" });

    if (self.former_output) |name| {
        ctx.gpa.free(name);
        self.former_output = null;
    }

    if (output) |name| {
        self.former_output = ctx.gpa.dupe(u8, name) catch |err| {
            log.err("dupe {s} failed: {}", .{ name, err });
            return;
        };
    }
}


pub fn set_tag(self: *Self, tag: u32) void {
    if (tag == 0) return;
    // The tabs of a host window are on the same tags: the host window takes
    // the tags with all its tabs, and the active tab stays active (HW23).
    if (self.host) |host| return host.set_tag(tag);
    const changed = self.tag != tag;
    self.set_own_tag(tag);
    // A window that can be in a host window joins one on its new tags.
    if (changed) self.update_host(.join);
}


/// The tags of this window alone: a window in no host window, or each tab
/// of a host window that takes new tags (host.set_tag).
pub fn set_own_tag(self: *Self, tag: u32) void {
    log.debug("<{*}> set tag: {b}", .{ self, tag });
    self.tag = tag;
    if (comptime build_options.bar_enabled) {
        if (self.output) |output| output.bar.damage(.tags);
    }
}


pub fn toggle_tag(self: *Self, mask: u32) void {
    if (self.tag ^ mask == 0) return;
    log.debug("<{*}> toggle tag: {b}", .{ self, mask });
    // As set_tag: the tabs of a host window have the same tags.
    self.set_tag(self.tag ^ mask);
}


pub fn place(self: *Self, pos: types.PlacePosition) void {
    switch (pos) {
        .top => self.rwm_window_node.placeTop(),
        .bottom => self.rwm_window_node.placeBottom(),
        .above => |node| self.rwm_window_node.placeAbove(node),
        .below => |node| self.rwm_window_node.placeBelow(node),
    }
}


/// Interactive moves may leave part of a floating window outside the output.
/// render() clips what is outside; the position and size stay intact. At
/// least one pixel of the window stays on the output.
pub fn move(self: *Self, x: ?i32, y: ?i32) void {
    self.unbound_move(x, y);
    self.keep_overlap();
}


/// Move a floating window back until one pixel of it or more is on its
/// output. Refer to floating.keep_overlap. The layout places tiled windows.
fn keep_overlap(self: *Self) void {
    const output = self.output orelse return;
    if (self.geometry_undefined or self.managed_by_layout()) return;
    const pos = floating_zig.keep_overlap(
        self.x, self.y, self.width, self.height,
        output.exclusive_width(), output.exclusive_height(),
    );
    self.unbound_move(pos.x, pos.y);
}


pub fn unbound_move(self: *Self, x: ?i32, y: ?i32) void {
    defer log.debug("<{*}> unbound move to (x: {}, y: {})", .{ self, self.x, self.y });

    if (x) |new_x| self.x = new_x;
    if (y) |new_y| self.y = new_y;
}


/// Fit the complete frame into a cell. Tiled windows keep their title bar
/// inside their geometry; floating windows have it above their geometry.
/// A tiled window filling the output stays maximized without a border inset.
pub fn place_cell(self: *Self, cell: floating_zig.Rect) void {
    const full = if (self.output) |output|
        self.managed_by_layout() and maximize_zig.fills_area(
            cell.x, cell.y, cell.width, cell.height,
            output.exclusive_width(), output.exclusive_height(),
        )
    else false;
    const border = if (full) 0 else ctx.cfg.border.width;
    const title = self.title_above();
    self.geometry_undefined = false;
    self.unbound_move(cell.x + border, cell.y + border + title);
    self.unbound_resize(@max(1, cell.width - 2 * border), @max(1, cell.height - 2 * border - title));
}


pub fn snap_to(
    self: *Self,
    edge: Edge
) void {
    const output = self.output orelse return;
    const border = ctx.cfg.border.width;
    var new_x: ?i32 = null;
    var new_y: ?i32 = null;

    switch (edge) {
        .top => new_y = border + self.title_above(),
        .bottom => new_y = @max(border + self.title_above(), output.exclusive_height() - self.height - border),
        .left => new_x = border,
        .right => new_x = @max(border, output.exclusive_width() - self.width - border),
    }

    self.move(new_x, new_y);
}


pub fn resize(self: *Self, width: ?i32, height: ?i32) void {
    defer log.debug(
        "<{*}> set dimensions to (width: {}, height: {})",
        .{ self, self.width, self.height },
    );

    // Keep client constraints, including when a dimensions event arrives
    // after a move offscreen. The output edge is not a size constraint.
    self.width = @max(width orelse self.width, self.min_width);
    self.height = @max(height orelse self.height, self.min_height);
    // A smaller window can lose its last pixels on the output.
    self.keep_overlap();

    if (self.swallowing_border) |*border| {
        border.damage();
    }
}


pub fn unbound_resize(self: *Self, width: ?i32, height: ?i32) void {
    defer log.debug(
        "<{*}> unbound set dimensions to (width: {}, height: {})",
        .{ self, self.width, self.height },
    );

    if (width) |new_width| self.width = new_width;
    if (height) |new_height| self.height = new_height;

    if (self.swallowing_border) |*border| {
        border.damage();
    }
}


/// A click on the close button of the title bar. Refer to force_close.zig.
pub fn close_button(self: *Self) void {
    const now = std.Io.Timestamp.now(ctx.io, .awake).toMilliseconds();
    switch (force_close.action(self.close_requested_ms, now)) {
        .close => {
            if (self.close_requested_ms == null) self.close_requested_ms = now;
            self.prepare_close();
        },
        .ask => {
            self.close_requested_ms = now;
            self.ask_kill() catch |err| {
                log.err("<{*}> ask to kill pid {} failed: {}", .{ self, self.pid, err });
                self.prepare_close();
            };
        },
    }
}


/// Run `kill_prompt` for the process of the window.
fn ask_kill(self: *Self) !void {
    const linux = std.os.linux;

    var path_buffer: [32]u8 = undefined;
    const exe_path = try std.fmt.bufPrintSentinel(&path_buffer, "/proc/{}/exe", .{ self.pid }, 0);
    var exe_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const rc = linux.readlink(exe_path, &exe_buffer, exe_buffer.len);
    const exe = if (linux.errno(rc) == .SUCCESS) force_close.exe_name(exe_buffer[0..rc]) else "";
    if (!force_close.may_kill(self.pid, std.c.getpid(), exe)) {
        log.info("<{*}> does not close, and kwm does not kill pid {} ({s})", .{ self, self.pid, exe });
        self.prepare_close();
        return;
    }

    const stat_path = try std.fmt.bufPrintSentinel(&path_buffer, "/proc/{}/stat", .{ self.pid }, 0);
    var stat_buffer: [1024]u8 = undefined;
    const fd = try posix.openZ(stat_path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    defer posix.close(fd);
    const stat = stat_buffer[0..try posix.read(fd, &stat_buffer)];
    const start = force_close.start_time(stat) orelse return error.NoStartTime;

    var arena_allocator: std.heap.ArenaAllocator = .init(ctx.gpa);
    defer arena_allocator.deinit();
    const arena = arena_allocator.allocator();

    var script_buffer: [512]u8 = undefined;
    const script = try force_close.script(&script_buffer, self.pid, start);
    const label = try std.fmt.allocPrint(arena, "{s} does not close", .{ self.title orelse self.app_id orelse "The window" });

    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(arena, &.{ "sh", "-c", script, "sh" });
    for (ctx.cfg.kill_prompt) |arg| {
        try argv.append(arena, try mem.replaceOwned(u8, arena, arg, "{title}", label));
    }
    log.info("<{*}> does not close, ask to kill pid {} ({s})", .{ self, self.pid, exe });
    ctx.spawn(argv.items);
}


pub inline fn prepare_close(self: *Self) void {
    log.debug("<{*}> prepare to close", .{ self });

    self.rwm_window.close();
}


pub fn prepare_move(self: *Self, state: MoveState) void {
    switch (state) {
        .start => |data| log.debug("<{*}> prepare to start moving, seat: {*}", .{ self, data.seat }),
        .stop => log.debug("<{*}> prepare to stop moving", .{ self }),
    }

    self.append_event(.{ .move = state });
}


pub fn prepare_band(self: *Self, state: BandState) void {
    switch (state) {
        .start => |data| log.debug("<{*}> prepare to start a drag of a band, seat: {*}", .{ self, data.seat }),
        .stop => log.debug("<{*}> prepare to stop the drag of a band", .{ self }),
    }

    self.append_event(.{ .band = state });
}


pub fn prepare_resize(self: *Self, state: ResizeState) void {
    switch (state) {
        .start => |data| log.debug("<{*}> prepare to start resizing, seat: {*}", .{ self, data.seat }),
        .stop => log.debug("<{*}> prepare to stop resizing", .{ self }),
    }

    self.append_event(.{ .resize = state });
}


pub fn prepare_fullscreen(self: *Self, output: ?*Output) void {
    if (output) |target_output| {
        log.debug("<{*}> prepare to fullscreen on {*}", .{ self, target_output });
    } else {
        log.debug("<{*}> prepare to fullscreen on window", .{ self });
    }


    self.append_event(.{ .fullscreen = output });
}


pub fn prepare_unfullscreen(self: *Self) void {
    log.debug("<{*}> prepare unfullscreen", .{ self });

    self.append_event(.unfullscreen);
}


pub fn set_border(self: *Self, width: i32, rgb: u32) void {
    log.debug("<{*}> set border: (width: {}, color: 0x{x})", .{ self, width, rgb });

    const color = utils.rgba(rgb);
    self.rwm_window.setBorders(
        .{
            .top = true,
            .bottom = true,
            .left = true,
            .right = true,
        },
        width,
        color.r,
        color.g,
        color.b,
        color.a,
    );
}


/// True when the client draws its own decorations (CSD).
pub fn uses_csd(self: *const Self) bool {
    return self.decoration_mode() == .csd;
}


/// The decorations that kwm asks the client to use: server side
/// decorations, except for a client without xdg-decoration. `decoration` is
/// the value of a window rule. Refer to decoration.zig.
fn decoration_mode(self: *const Self) Decoration {
    const rule: ?decoration_zig.Mode = if (self.decoration) |d| switch (d) {
        .csd => .csd,
        .ssd => .ssd,
    } else null;
    const default: decoration_zig.Mode = switch (ctx.cfg.default_window_decoration) {
        .csd => .csd,
        .ssd => .ssd,
    };
    return switch (decoration_zig.mode(rule, self.decoration_hint == .only_supports_csd, default)) {
        .csd => .csd,
        .ssd => .ssd,
    };
}


/// Tell the client the decorations to use. The decoration hint can change
/// after the start, for example when the client creates its xdg-decoration
/// object late.
fn sync_decoration(self: *Self) void {
    const mode = self.decoration_mode();
    if (self.decoration_sent == mode) return;
    self.decoration_sent = mode;

    log.debug("<{*}> decoration: {s}", .{ self, @tagName(mode) });

    switch (mode) {
        .csd => self.rwm_window.useCsd(),
        .ssd => self.rwm_window.useSsd(),
    }
}


/// True when `surface` is a surface of a decoration that kwm draws for the
/// window: the title bar, or the border and its strips. A press on it can
/// move a floating window. Refer to seat.zig.
pub fn owns_title_bar(self: *const Self, surface: *wl.Surface) bool {
    if (comptime build_options.bar_enabled) {
        if (self.title_bar) |*title_bar| return title_bar.wl_surface == surface;
    }
    return false;
}


pub fn owns_decoration(self: *const Self, surface: *wl.Surface) bool {
    if (comptime build_options.bar_enabled) {
        if (self.title_bar) |*title_bar| {
            if (title_bar.wl_surface == surface) return true;
        }
    }
    if (self.raised_border) |*raised| {
        if (raised.wl_surface == surface) return true;
        for (&raised.strips) |*strip| {
            if (strip.wl_surface == surface) return true;
        }
    }
    // The bands between the panes of the host window are decorations of
    // its window in the layout. Refer to host.zig.
    if (self.host) |host| if (host.band_owner == self and host.owns_band(surface)) return true;
    return false;
}


/// True when the window, or its host window, has a title bar: not
/// maximized, not filling the output (DC1). The bar shows the title of a
/// window without one (BR8). Refer to decoration.zig.
pub fn host_title_bar(self: *const Self) bool {
    if (comptime !build_options.bar_enabled) return false;
    if (!ctx.cfg.title_bar) return false;
    return decoration_zig.has_title_bar(.{
        .ssd = !self.uses_csd(),
        .maximized = self.host_maximized(),
        .fills_output = self.host_fills_output(),
        .fullscreen = self.fullscreen != .none,
    });
}


/// True when the bar shows this window in its title area also without the
/// focus (BR12): it is maximized, or fills the output, so it has no title
/// bar of its own. Refer to decoration.holds_bar and context.bar_window_in.
pub fn holds_bar(self: *const Self) bool {
    return decoration_zig.holds_bar(.{
        .maximized = self.host_maximized(),
        .fills_output = self.host_fills_output(),
    });
}


/// True when the window has a title bar of its own: the title bar of its
/// host window (or of the window alone), or the row of its pane in a host
/// window with panes; when that host window holds the bar (it is maximized
/// or fills the output), the bar shows the rows of the panes of the top
/// row, and only a pane below it has a row of its own (HW16, HW20).
pub fn has_title_bar(self: *const Self) bool {
    if (self.host_title_bar()) return true;
    if (comptime !build_options.bar_enabled) return false;
    const host = self.host orelse return false;
    return split_tree.pane_has_row(ctx.cfg.title_bar, !self.uses_csd(), self.fullscreen != .none, host.pane_count(), self.pane_top, self.holds_bar());
}


/// True when the window is maximized, or the window of its host window in
/// the layout is: a maximized host window is maximized with all its panes.
fn host_maximized(self: *const Self) bool {
    if (self.maximize) return true;
    const host = self.host orelse return false;
    const active = host.active_window() orelse return false;
    return active.maximize;
}


/// True when the window fills the output, or the window of its host window
/// in the layout does: a host window that fills the output is so with all
/// its panes (HW20). Only the window in the layout has the geometry of the
/// place from the layout; the active tab of another pane keeps the geometry
/// of the place of before (host.take_place), so its own `fills_output` is
/// not the state of the host window.
fn host_fills_output(self: *const Self) bool {
    const host = self.host orelse return self.fills_output();
    const active = host.active_window() orelse return self.fills_output();
    return active.fills_output();
}


/// True when the window shows in a pane of its host window with panes
/// (HW15): its place is `pane_rect`, not its geometry.
pub fn in_pane(self: *const Self) bool {
    return self.pane_rect != null;
}


/// The place where the window shows, in the exclusive area of the output:
/// its pane within its host window (HW15), else its geometry.
pub fn shown(self: *const Self) drag_zig.Area {
    if (self.pane_rect) |r| return .{ .x = r.x, .y = r.y, .width = r.w, .height = r.h };
    return .{ .x = self.x, .y = self.y, .width = self.width, .height = self.height };
}


/// The height of the row of tabs (or of the title bar) inside the place
/// where the window shows; 0: above it, or none. Refer to `title_inset`.
pub fn row_inset(self: *const Self) i32 {
    return self.title_inset();
}


/// The height of the title bar above the place of the host window of the
/// window: the title bar of a floating host window, with the rows of its
/// top row (HW16). 0: the title bar is inside the place, or there is none.
pub fn title_above_host(self: *const Self) i32 {
    return if (self.host_title_bar() and !self.managed_by_layout()) self.title_height() else 0;
}


/// The height of the title bar of the window: the tab bar of a host window
/// is taller than a title bar. Refer to tab_bar.zig.
pub fn title_height(self: *const Self) i32 {
    return if (self.host != null) tab_bar.height else decoration_zig.height;
}


/// The height of the title bar in the place of a tiled window, or of the
/// row of a pane inside its place (a pane below the top row, or a pane of
/// a maximized host window: HW16, HW20). The window gets the rest of its
/// place.
fn title_inset(self: *const Self) i32 {
    if (!self.has_title_bar()) return 0;
    return if (split_tree.row_inside(self.managed_by_layout(), self.pane_top, self.host_maximized())) self.title_height() else 0;
}


/// The height of the title bar above a floating window. A floating window
/// keeps its own size, and the title bar goes above it; so do the rows of
/// the top row of its panes.
fn title_above(self: *const Self) i32 {
    if (!self.has_title_bar()) return 0;
    return if (split_tree.row_inside(self.managed_by_layout(), self.pane_top, self.host_maximized())) 0 else self.title_height();
}


/// The title bar of the window in the coordinates of the compositor: at the
/// top of the place of a tiled window, above a floating window. null: no
/// title bar.
pub fn title_bar_area(self: *const Self) ?drag_zig.Area {
    if (!self.has_title_bar()) return null;
    const output = self.output orelse return null;
    const shown_ = self.shown();
    return .{
        .x = output.exclusive_x() + shown_.x,
        .y = output.exclusive_y() + shown_.y - self.title_above(),
        .width = shown_.width,
        .height = self.title_height(),
    };
}


/// The gap of the tabs of the host window of this window under the pointer
/// at (`x`, `y`) in the coordinates of the compositor, for a drop. null: the
/// pointer is not on the tab bar. Refer to host.zig.
pub fn tab_drop_index(self: *const Self, x: i32, y: i32) ?usize {
    if (comptime !build_options.bar_enabled) return null;
    const area = self.title_bar_area() orelse return null;
    if (!drag_zig.contains(area, x, y)) return null;
    const title_bar = &(self.title_bar orelse return null);
    return title_bar.drop_index(x - area.x);
}


/// The mark of a drop at the gap `index` of the tabs: a line between the
/// tabs, in the coordinates of the compositor.
pub fn tab_drop_mark(self: *const Self, index: usize) ?drag_zig.Area {
    if (comptime !build_options.bar_enabled) return null;
    const area = self.title_bar_area() orelse return null;
    const title_bar = &(self.title_bar orelse return null);
    const mark = title_bar.drop_mark(index) orelse return null;
    return .{ .x = area.x + mark.x, .y = area.y + mark.y, .width = mark.width, .height = mark.height };
}


/// The space on each side between a tiled window with client side decorations
/// and its place in the layout. The frame of the client goes into it. A
/// maximized or fullscreen window has no frame. A tiled window that fills the
/// output is maximized for the client, thus it has no frame either. A window
/// without the outline takes the pixel of the outline. Refer to
/// decoration.zig.
fn csd_margin(self: *const Self) i32 {
    if (!self.uses_csd() or !self.managed_by_layout()) return 0;
    if (self.maximize or self.fullscreen != .none or self.fills_output()) return 0;
    return decoration_zig.csd_margin(
        ctx.cfg.border.csd_margin,
        ctx.cfg.border.width,
        ctx.cfg.border.style == .raised,
        self.shows_outline(),
    );
}


/// True when the layout gives a tiled window all of the output, for example
/// the one window with smart_gaps.
fn fills_output(self: *const Self) bool {
    if (!self.managed_by_layout()) return false;
    const output = self.output orelse return false;
    return maximize_zig.fills_area(
        self.x, self.y, self.width, self.height,
        output.exclusive_width(), output.exclusive_height(),
    );
}


/// The place of the window in its workspace: the windows on the visible tags
/// of its output. Refer to maximize.zig.
fn workspace_place(self: *Self) maximize_zig.Place {
    var result: maximize_zig.Place = .{
        .tiled = self.managed_by_layout(),
        .fills_output = self.fills_output(),
        .other_tiled = false,
        .other_window = false,
    };
    const output = self.output orelse return result;
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |window| {
        if (window == self or !window.is_visible_in(output)) continue;
        result.other_window = true;
        if (window.managed_by_layout()) result.other_tiled = true;
    }
    return result;
}


/// Do what maximize.zig gives for a request of the client.
fn apply_maximize_action(self: *Self, action: maximize_zig.Action) void {
    switch (action) {
        .none => {},
        .maximize => self.toggle_maximize(true),
        .unmaximize => self.toggle_maximize(false),
        .tile => self.toggle_floating(false),
    }
}


/// Give the window the maximize capability only when it can maximize itself.
/// The client can then hide its maximize button. Refer to maximize.zig.
fn sync_capabilities(self: *Self) void {
    const maximize = maximize_zig.can_maximize(self.workspace_place());
    if (self.maximize_capability == maximize) return;
    self.maximize_capability = maximize;

    log.debug("<{*}> maximize capability: {}", .{ self, maximize });

    self.rwm_window.setCapabilities(.{
        .window_menu = false,
        .maximize = maximize,
        .fullscreen = true,
        .minimize = false,
    });
}


/// Tell the client that it is maximized when kwm maximizes it, and also when
/// it fills the output. The client then draws no frame. The win98 GTK theme
/// also hides the default title bar of a maximized window.
fn sync_maximized(self: *Self) void {
    const maximized = self.maximize_state.sync(self.maximize, self.fills_output()) orelse return;

    log.debug("<{*}> inform maximized: {}", .{ self, maximized });

    if (maximized) {
        self.rwm_window.informMaximized();
    } else {
        self.rwm_window.informUnmaximized();
    }
}


/// The space around a maximized window. A client with its own decorations
/// draws no frame when it is maximized, so with the raised style it fills
/// the output.
pub fn maximize_border(self: *const Self) i32 {
    if (ctx.cfg.border.style == .raised and self.uses_csd()) return 0;
    return ctx.cfg.border.width;
}


/// Draw, change or remove the raised border. A window that fills the output
/// has no border. A window with client side decorations draws its own frame
/// outside its geometry, in the space of the border (for example the GTK
/// theme). When it is tiled and `border.csd_margin` is more than 0, it gets
/// only the outline. Else it has no border.
fn render_raised_border(self: *Self) void {
    const border = ctx.cfg.border.width;

    // A host window with panes has one border, around its place: its window
    // in the layout draws it, at an offset from its pane; the active tabs
    // of the other panes draw none (HW15).
    const frame = self.host_frame();
    if (self.in_pane() and frame == null) {
        if (self.raised_border) |*raised| {
            raised.deinit();
            self.raised_border = null;
        }
        return;
    }

    // The flat style: river draws the border around the window only. The
    // border of a window with a title bar goes around the title bar too, thus
    // kwm draws it. Refer to `uses_river_border`.
    if (ctx.cfg.border.style == .flat) {
        if (self.uses_river_border() or border <= 0) {
            if (self.raised_border) |*raised| {
                raised.deinit();
                self.raised_border = null;
            }
            return;
        }
        if (self.raised_border == null) {
            self.raised_border = @as(RaisedBorder, undefined);
            self.raised_border.?.init(self) catch |err| {
                self.raised_border = null;
                log.err("<{*}> init raised border failed: {}", .{ self, err });
                return;
            };
        }
        if (frame) |f| {
            self.raised_border.?.render_flat(f.width, f.height, border, f.top, self.border_color(if (self.border_focused) ctx.cfg.border.color.focus else ctx.cfg.border.color.unfocus), f.dx, f.dy);
            return;
        }
        self.raised_border.?.render_flat(
            self.width,
            // A collapsed window of the deck: around the title bar only.
            if (self.collapsed) 0 else self.height - self.title_inset(),
            border,
            self.title_height(),
            self.border_color(if (self.border_focused) ctx.cfg.border.color.focus else ctx.cfg.border.color.unfocus),
            0,
            0,
        );
        return;
    }

    const csd = self.uses_csd();
    const margin = self.csd_margin();
    if (ctx.cfg.border.style != .raised or border <= 0 or self.fullscreen == .output or (csd and margin <= 0)) {
        if (self.raised_border) |*raised| {
            raised.deinit();
            self.raised_border = null;
        }
        return;
    }

    if (self.raised_border == null) {
        self.raised_border = @as(RaisedBorder, undefined);
        self.raised_border.?.init(self) catch |err| {
            self.raised_border = null;
            log.err("<{*}> init raised border failed: {}", .{ self, err });
            return;
        };
    }

    // A tiled window with client side decorations draws its frame in the
    // margin and in the border. kwm draws only the outline around it, in the
    // same place as the outline of a window with a raised border.
    if (csd and !self.shows_outline()) {
        if (self.raised_border) |*raised| {
            raised.deinit();
            self.raised_border = null;
        }
        return;
    }
    if (csd) {
        const bevel = self.border_bevel();
        if (self.raised_border) |*raised| {
            raised.render(
                @max(self.width - 2 * margin, self.min_width),
                @max(self.height - 2 * margin, self.min_height),
                border + margin,
                0,
                true,
                .{ .face = 0, .highlight = 0, .shadow = 0, .frame = 0, .outline = bevel.outline },
                0,
                0,
            );
        }
        return;
    }

    if (frame) |f| {
        if (self.raised_border) |*raised| {
            raised.render(f.width, f.height, border, f.top, self.shows_outline(), self.border_bevel(), f.dx, f.dy);
        }
        return;
    }

    // A maximized window fills the output, less the border. A tiled window
    // with a title bar has it at the top of its place, and a floating window
    // above it: the border goes around the window and the title bar.
    // A collapsed window of the deck shows only its title bar: the border goes
    // around the title bar.
    const width, const height = if (self.maximize)
        .{ self.output.?.exclusive_width() - 2 * border, self.output.?.exclusive_height() - 2 * border }
    else if (self.collapsed and self.has_title_bar())
        .{ self.width, 0 }
    else
        .{ self.width, self.height - self.title_inset() };
    const top: i32 = if (self.has_title_bar()) self.title_height() else 0;

    if (self.raised_border) |*raised| {
        raised.render(
            width,
            height,
            border,
            top,
            self.shows_outline(),
            self.border_bevel(),
            0,
            0,
        );
    }
}


/// The border of a host window with panes, drawn by its window in the
/// layout around the place of the host window (HW15): the size of the
/// place without the title bar above it (`top`), and the offset of the
/// place from the pane where the window shows. null: the window is not
/// that window, or its host window has one pane.
fn host_frame(self: *const Self) ?split_tree.HostFrame {
    const host = self.host orelse return null;
    if (!self.in_pane() or host.active_window() != self) return null;
    const p = host.place() orelse return null;
    const s = self.shown();
    return split_tree.host_frame(
        p,
        .{ .x = s.x, .y = s.y, .w = s.width, .h = s.height },
        self.title_above_host(),
        if (self.has_title_bar()) self.title_height() else 0,
        self.title_inset(),
    );
}


/// river draws the border of the flat style around the window. A window with
/// a title bar has its border around the title bar too: kwm draws it.
pub fn uses_river_border(self: *const Self) bool {
    return ctx.cfg.border.style == .flat and !self.has_title_bar();
}


/// The raised border has the outline of `border.raised.outline`.
fn shows_outline(self: *const Self) bool {
    return switch (ctx.cfg.border.raised.outline) {
        .all => true,
        .sandboxes => self.sandbox_name != null and self.sandbox_has_label,
        .csd => self.uses_csd(),
        .none => false,
    };
}


/// The colors of the raised border. The window of a sandbox uses the GTK
/// theme of the sandbox, and has an outline in the color of the sandbox.
pub fn border_bevel(self: *const Self) config.Bevel {
    if (self.sandbox_name == null) return theme.bevel(self.border_focused);

    var bevel = theme.bevel_of(self.sandbox_theme(), self.border_focused);
    bevel.outline = self.border_color(bevel.outline);
    return bevel;
}


/// The border color of the window. The window of a sandbox has the color of
/// the sandbox, dim when the window does not have the focus. Other windows
/// have `color`.
pub fn border_color(self: *const Self, color: u32) u32 {
    if (self.sandbox_name == null) return color;
    return sandbox.name_color(self.sandbox_color, self.border_focused, self.sandbox_warning != null);
}


/// Read the sandbox of the client from its cgroup, and verify it with the
/// security context of the client. Refer to sandbox.zig.
fn read_sandbox(self: *Self) void {
    self.clear_sandbox();
    defer if (comptime build_options.bar_enabled) {
        if (self.output) |output| output.bar.damage(.title);
        // The label draws again: its name can change with the same color.
        if (self.sandbox_label) |*label| label.drawn = null;
    };
    // A window of a sandbox joins the host window of its sandbox.
    defer self.update_host(.join);

    var buffer: [sandbox.buffer_size]u8 = undefined;
    const info = sandbox.read(self.pid, &buffer);

    if (!sandbox.verify(info, self.security_context)) {
        self.set_sandbox_warning(info) catch |err| {
            log.err("<{*}> sandbox warning failed: {}", .{ self, err });
        };
        return;
    }

    // No sandbox to read (no configuration file, or no process) and no
    // security context: the window is on the host.
    const i = info orelse {
        self.sandbox_host = true;
        return;
    };
    log.debug("<{*}> sandbox: {s}, color: 0x{x}", .{ self, i.name, i.color });

    self.sandbox_name = ctx.gpa.dupe(u8, i.name) catch return;
    self.sandbox_color = i.color;
    self.sandbox_has_label = i.has_label();
    self.sandbox_host = i.host;
    if (i.gtk_theme) |name| {
        self.sandbox_gtk_theme = ctx.gpa.dupe(u8, name) catch null;
    }
    if (i.gtk_theme_dark) |name| {
        self.sandbox_gtk_theme_dark = ctx.gpa.dupe(u8, name) catch null;
    }
}


/// The cgroup and the security context of the client do not agree: the
/// window shows the warning label in the warning color, without the GTK
/// theme of a sandbox.
fn set_sandbox_warning(self: *Self, info: ?sandbox.Info) !void {
    var label: std.Io.Writer.Allocating = .init(ctx.gpa);
    defer label.deinit();
    try sandbox.write_warning_label(&label.writer, info, self.security_context);
    var warning: std.Io.Writer.Allocating = .init(ctx.gpa);
    defer warning.deinit();
    try sandbox.write_warning(&warning.writer, info, self.security_context, self.pid);

    log.warn("<{*}> {s}: {s}", .{ self, label.written(), warning.written() });

    self.sandbox_name = try label.toOwnedSlice();
    self.sandbox_warning = try warning.toOwnedSlice();
    self.sandbox_color = sandbox.warning_color;
    self.sandbox_has_label = true;
    if (info) |i| if (!i.host) {
        self.sandbox_cgroup_name = try ctx.gpa.dupe(u8, i.name);
    };
}


fn clear_sandbox(self: *Self) void {
    if (self.sandbox_name) |name| ctx.gpa.free(name);
    if (self.sandbox_warning) |text| ctx.gpa.free(text);
    if (self.sandbox_cgroup_name) |name| ctx.gpa.free(name);
    if (self.sandbox_gtk_theme) |name| ctx.gpa.free(name);
    if (self.sandbox_gtk_theme_dark) |name| ctx.gpa.free(name);
    self.sandbox_name = null;
    self.sandbox_warning = null;
    self.sandbox_cgroup_name = null;
    self.sandbox_gtk_theme = null;
    self.sandbox_gtk_theme_dark = null;
    self.sandbox_color = sandbox.default_color;
    self.sandbox_has_label = false;
    self.sandbox_host = false;
}


/// The security context of the client, from river. kwm verifies the sandbox
/// again in the next manage sequence.
pub fn set_security_context(self: *Self, context: sandbox.SecurityContext) void {
    self.clear_security_context();
    self.security_context = .{ .context = .{
        .engine = if (context.engine) |s| ctx.gpa.dupe(u8, s) catch null else null,
        .app_id = if (context.app_id) |s| ctx.gpa.dupe(u8, s) catch null else null,
        .instance_id = if (context.instance_id) |s| ctx.gpa.dupe(u8, s) catch null else null,
    } };
    self.sandbox_pending = true;
}


fn clear_security_context(self: *Self) void {
    switch (self.security_context) {
        .context => |c| {
            if (c.engine) |s| ctx.gpa.free(s);
            if (c.app_id) |s| ctx.gpa.free(s);
            if (c.instance_id) |s| ctx.gpa.free(s);
            // The compositor gives security contexts.
            self.security_context = .none;
        },
        .unknown, .none => {},
    }
}


/// Draw, move or remove the label of the sandbox. A fullscreen window and a
/// window on the host have no label.
fn render_sandbox_label(self: *Self) void {
    if (comptime !build_options.bar_enabled) return;

    const name = self.sandbox_name orelse return self.remove_sandbox_label();
    const output = self.output orelse return self.remove_sandbox_label();
    // A window with a title bar shows the name of its sandbox in the title
    // bar. A maximized window shows it in the bar. Refer to
    // decoration.sandbox_name_in_bar.
    if (
        !ctx.cfg.sandbox.label
        or !self.sandbox_has_label
        or self.fullscreen != .none
        or self.content_width <= 0
        or self.has_title_bar()
        or decoration_zig.sandbox_name_in_bar(.{
            .maximized = self.maximize,
            .fills_output = self.fills_output(),
            .bar_shows_window = self.bar_shows_title(output),
        })
    ) {
        return self.remove_sandbox_label();
    }

    if (self.sandbox_label == null) {
        self.sandbox_label = @as(SandboxLabel, undefined);
        self.sandbox_label.?.init(self) catch |err| {
            self.sandbox_label = null;
            log.err("<{*}> init sandbox label failed: {}", .{ self, err });
            return;
        };
    }

    self.sandbox_label.?.render(
        &output.bar,
        name,
        self.sandbox_color,
        // A warning is never dim.
        self.border_focused or self.sandbox_warning != null,
        self.content_width,
        self.outline_inset(),
    );
}


/// The bar of `output` shows the title of this window: it is the window of
/// the bar (the maximized window, or the one that fills the output, also
/// without the focus; else the focused window: BR12), and the bar shows a
/// title for it. Refer to bar.draw_title.
fn bar_shows_title(self: *Self, output: *Output) bool {
    const area = ctx.cfg.bar.title orelse return false;
    if (output.bar.hidden) return false;
    if (ctx.bar_window_in(output) != self) return false;
    return decoration_zig.bar_shows_title(area.only_without_title_bar, self.has_title_bar());
}


/// The space between the window and the inner side of its outline, the same
/// values as render_raised_border. 0: river draws the border outside the
/// window (the flat style), or the window has no outline.
fn outline_inset(self: *const Self) i32 {
    const border = ctx.cfg.border.width;
    if (ctx.cfg.border.style != .raised or border <= 0 or self.fullscreen == .output) return 0;

    // The ring of the raised border around the window. A window with client
    // side decorations has its frame in the margin and in the border.
    const ring = if (self.uses_csd()) blk: {
        const margin = self.csd_margin();
        if (margin <= 0) return 0;
        break :blk border + margin;
    } else border;

    // A ring of 3 pixels or more has the outline in its outside pixel.
    return if (ring >= 3 and self.shows_outline()) ring - 1 else ring;
}


/// Draw, move or remove the title bar. Refer to title_bar.zig.
fn render_title_bar(self: *Self) void {
    if (comptime !build_options.bar_enabled) return;

    // The bar can show the title only while the window has no title bar.
    // Refer to `bar.title.only_without_title_bar`.
    const had_title_bar = self.title_bar != null;
    defer if ((self.title_bar != null) != had_title_bar) {
        if (self.output) |o| o.bar.damage(.title);
    };

    const output = self.output orelse return self.remove_title_bar();
    if (!self.has_title_bar() or self.shown().width <= 0) return self.remove_title_bar();

    if (self.title_bar == null) {
        self.title_bar = @as(TitleBar, undefined);
        self.title_bar.?.init(self) catch |err| {
            self.title_bar = null;
            log.err("<{*}> init title bar failed: {}", .{ self, err });
            return;
        };
    }

    const theme_name = self.title_theme();
    var bevel = theme.bevel_of(theme_name, true);
    bevel.outline = 0;
    const pane: ?*Host.Pane = if (self.host) |host| host.pane_of(self) else null;
    self.title_bar.?.render(&output.bar, .{
        .width = self.shown().width,
        .focused = self.border_focused,
        .title = self.title orelse "",
        .app_id = self.app_id,
        // The tag of a tab bar, or the name of a title bar.
        .sandbox = if (self.host != null) self.tab_tag() else self.title_sandbox(),
        .colors = theme.title_colors_of(theme_name, self.border_focused),
        .bevel = bevel,
        .host = self.host,
        .pane = pane,
        .tag = if (pane) |p| self.host.?.has_tag(p) else true,
        .busy = activity_zig.busy(self.activity),
    });
}


/// The sandbox of the title, before the close button in the title bar and
/// at the right end of the title in the bar. null: no sandbox, or the host.
/// A window on the host shows no sandbox name (BR8).
pub fn title_sandbox(self: *const Self) ?TitleBar.Sandbox {
    if (!self.sandbox_has_label) return null;
    const name = self.sandbox_name orelse return null;
    return .{ .name = name, .color = self.sandbox_color, .warning = self.sandbox_warning != null };
}


/// The tag of the tab bar of the host window of the window (HW7): the name
/// of its sandbox on its color, or "host" on a neutral color of the theme
/// for a window of the host (tab_row.tag_color). null: no sandbox, and not
/// on the host.
pub fn tab_tag(self: *const Self) ?TitleBar.Sandbox {
    if (self.sandbox_host) return .{ .name = tabs_zig.host_key, .color = self.sandbox_color, .host = true };
    return self.title_sandbox();
}


/// The GTK theme of the title, in the title bar and in the bar. A window of a
/// sandbox uses the GTK theme of its sandbox, as its border.
pub fn title_theme(self: *const Self) ?[]const u8 {
    return if (self.sandbox_name != null) self.sandbox_theme() else null;
}


/// The GTK theme of the sandbox in the color scheme of the host: the dark
/// theme when the host prefers dark. Refer to sandbox.gtk_theme_of.
fn sandbox_theme(self: *const Self) ?[]const u8 {
    return sandbox.gtk_theme_of(self.sandbox_gtk_theme, self.sandbox_gtk_theme_dark, theme.prefer_dark);
}


fn remove_title_bar(self: *Self) void {
    if (comptime !build_options.bar_enabled) return;

    if (self.title_bar) |*title_bar| {
        title_bar.deinit();
        self.title_bar = null;
    }
}


fn remove_sandbox_label(self: *Self) void {
    if (comptime !build_options.bar_enabled) return;

    if (self.sandbox_label) |*label| {
        label.deinit();
        self.sandbox_label = null;
    }
}


/// The pointer moves a tiled window far enough: the window becomes floating,
/// with the size that it had in the layout. With `whole_host`, the move is
/// of the host window (a press on its tag or on the empty part of its tab
/// bar, or the pointer binding): it floats with all its tabs, which keep
/// it (HW21 of FEATURES.md); else the window alone floats, and leaves its
/// host window (HW9, HW11). Refer to drag.zig and host.zig.
pub fn float_from_drag(self: *Self, width: i32, height: i32, whole_host: bool) void {
    if (whole_host and self.host != null) {
        self.host.?.set_floating(true);
    } else {
        self.toggle_floating(true);
    }
    self.unbound_resize(width, height);
    ctx.manage_dirty(@src());
}


/// The pointer moves a window by its title in the bar: it floats, not
/// maximized. A window that had a place as large as the output (`full`) gets
/// the floating size that kwm remembers or two thirds of the output; another
/// window keeps its size at the start of the move. Its title bar goes under
/// the pointer, at the same place along the width. `start_x`, `start_width`
/// and `start_height` are the place of the window at the press at `press_x`.
/// The pointer is at (`pointer_x`, `pointer_y`). The coordinates of the
/// pointer are those of the compositor. With `whole_host`, the bar showed
/// the tabs of the host window of the window (HW12) and the move is of the
/// host window (HW21): it floats with all its tabs, which keep it, and the
/// maximized state ends for all of them; else the window alone floats, and
/// leaves its host window (HW11): a window without a host window, or a tab
/// dragged out of the bar (HW21), whose host window stays maximized with
/// the other tabs (HW20). Refer to drag.zig and host.zig.
pub fn detach_from_bar(
    self: *Self,
    start_x: i32,
    start_width: i32,
    start_height: i32,
    full: bool,
    press_x: i32,
    pointer_x: i32,
    pointer_y: i32,
    whole_host: bool,
) void {
    const output = self.output orelse return;
    const current: drag_zig.Size = .{ .width = start_width, .height = start_height };
    const remembered: ?drag_zig.Size =
        if (!ctx.cfg.remember_floating_geometry) null
        else if (self.floating_geometry) |g| .{ .width = g.width, .height = g.height }
        else null;

    if (whole_host and self.host != null) {
        self.host.?.set_floating(true);
        self.host.?.unmaximize();
    } else {
        // A tab of a floating host window that fills the output does not
        // change its floating state: it leaves the host window here.
        if (self.floating and self.host != null) {
            self.leave_host();
            self.update_host(.own);
        }
        self.toggle_floating(true);
        self.toggle_maximize(false);
    }

    const size = drag_zig.detach_size(full, current, remembered, .{
        .width = output.exclusive_width(),
        .height = output.exclusive_height(),
    });
    self.unbound_resize(size.width, size.height);
    const origin_x = output.exclusive_x();
    const origin_y = output.exclusive_y();
    const target = drag_zig.detach_place(
        size,
        start_x,
        start_width,
        press_x - origin_x,
        pointer_x - origin_x,
        pointer_y - origin_y,
        self.title_above(),
        @divFloor(decoration_zig.caption_height, 2),
    );
    self.unbound_move(target.x, target.y);
    ctx.manage_dirty(@src());
}


pub fn toggle_floating(self: *Self, flag: ?bool) void {
    const floating = flag orelse !self.floating;
    if (self.floating == floating) return;
    self.set_floating(floating, .own);

    // A window that kwm maximizes ignores the layout and the floating state.
    // Thus a change of the floating state also ends the maximized state.
    self.toggle_maximize(false);
}


/// The floating state of the window changes with its host window, which
/// floats or is tiled with all its tabs (host.set_floating, HW21 of
/// FEATURES.md): the window keeps its host window. `toggle_floating` is
/// the change of one window (HW11).
pub fn toggle_floating_in_host(self: *Self, floating: bool) void {
    if (self.floating == floating) return;
    self.set_floating(floating, .keep);
    self.toggle_maximize(false);
}


/// What the host window of a window does when its floating state changes.
pub const FloatingHost = enum {
    /// The window leaves its host window and gets one of its own: a host
    /// window is tiled or floating with all its tabs (HW11).
    own,
    /// The host window changes with all its tabs: the window keeps it
    /// (HW21).
    keep,
};


fn set_floating(self: *Self, floating: bool, host_mode: FloatingHost) void {
    self.floating = floating;
    self.layer_managed = false;
    self.floating_changed = true;
    // The layout gives the geometry of a tiled window. A window that kwm made
    // floating before its first dimensions event (auto-floating) has no
    // geometry yet: without this, that event would place it as a floating
    // window.
    if (!floating) self.geometry_undefined = false;

    log.debug("<{*}> set floating: {}", .{ self, self.floating });

    if (comptime build_options.bar_enabled) {
        if (self.output) |output| {
            output.bar.damage(.title);
        }
    }

    // A host window is tiled or floating with all its tabs: a window that
    // changes its floating state leaves its host window (the other tabs
    // keep their state) and gets a host window of its own. When the host
    // window changes with all its tabs, the window keeps it.
    if (host_mode == .own) {
        self.leave_host();
        self.update_host(.own);
    }

    if (ctx.cfg.remember_floating_geometry) {
        if (self.floating) {
            if (self.floating_geometry) |geometry| {
                self.unbound_move(geometry.x, geometry.y);
                self.unbound_resize(geometry.width, geometry.height);
            }
        } else {
            self.floating_geometry = .{
                .x = self.x,
                .y = self.y,
                .width = self.width,
                .height = self.height,
            };
        }
    }
    if (self.floating) self.show_title_bar();
}


/// A floating window shows its title bar. The title bar of a floating window
/// is above its place, with the border around it: a window that floats at
/// the top of the usable area would have them under the bar of kwm, or above
/// the output. The window goes down first, then shows the title bar (and
/// the tabs of a host window: a drop on them is possible then).
fn show_title_bar(self: *Self) void {
    // A window that fills the output has no title bar, but gets one as soon
    // as it goes down: it goes down by the height of the title bar too.
    const title = decoration_zig.has_title_bar(.{
        .ssd = !self.uses_csd() and ctx.cfg.title_bar,
        .maximized = self.maximize,
        .fills_output = false,
        .fullscreen = self.fullscreen != .none,
    });
    const top = ctx.cfg.border.width + (if (title) self.title_height() else 0);
    if (self.y >= top) return;
    log.debug("<{*}> goes down to {} to show its title bar", .{ self, top });
    self.unbound_move(null, top);
}


pub fn toggle_maximize(self: *Self, flag: ?bool) void {
    const maximize = flag orelse !self.maximize;
    if (self.maximize == maximize) return;

    log.debug("<{*}> toggle maximize: {}", .{ self, maximize });

    // A maximized window is not floating. It stays tiled after it loses the
    // maximized state. A host window is tiled or floating with all its tabs:
    // the maximize of a tab of a floating host window tiles the host window
    // with all of them, which keep it, and the host window is maximized with
    // all its panes (HW20, HW21). The host window is tiled before the window
    // is maximized: `toggle_floating_in_host` ends the maximized state of
    // each tab, which this window does not have yet.
    if (maximize and self.floating) {
        if (self.host) |host| host.set_floating(false) else self.set_floating(false, .own);
    }

    self.maximize = maximize;
    self.append_event(.{ .maximize = self.maximize });

    if (self.swallowing_border) |*border| {
        border.damage();
    }
}


pub fn toggle_sticky(self: *Self) void {
    log.debug("<{*}> toggle sticky: {}", .{ self, !self.sticky });

    self.sticky = !self.sticky;

    if (comptime build_options.bar_enabled) {
        if (self.output) |output| output.bar.damage(.title);
    }
}


/// The edges of the border of this window under the pointer at (`x`, `y`)
/// on `surface`. null: `surface` is not a part of the border of this window,
/// or the pointer is not on the border.
pub fn border_edges(self: *const Self, surface: *wl.Surface, x: i32, y: i32) ?ResizeDirection {
    const raised = if (self.raised_border) |*raised| raised else return null;
    return raised.edges_at(surface, x, y);
}


/// The edges that a press on the `edges` of the border resizes. A floating
/// window resizes from the edges that its client lets move. A tiled window
/// resizes its column, from the edge that faces the next column. null: the
/// press does not resize the window. Refer to border_resize.zig.
pub fn border_resize_edges(self: *Self, edges: ResizeDirection) ?ResizeDirection {
    if (self.maximize or self.fullscreen != .none) return null;
    if (!self.managed_by_layout()) return border_resize.resizable(edges, self.size_hint);
    const column = self.column_plan(edges) orelse return null;
    return column.plan.direction();
}


/// The size of a floating window in one direction after a resize of `delta`
/// pixels by the user from `start`. Refer to border_resize.zig.
pub fn user_size(self: *const Self, axis: border_resize.Axis, start: i32, delta: i32) i32 {
    return switch (axis) {
        .horizontal => border_resize.size(start, delta, ctx.cfg.resize.min_width, self.size_hint.min_width, self.size_hint.max_width),
        .vertical => border_resize.size(start, delta, ctx.cfg.resize.min_height, self.size_hint.min_height, self.size_hint.max_height),
    };
}


/// The minimum of a column of a tiled layout, along `axis`: the minimum size
/// of the configuration, with the border and the title bar.
fn min_column(axis: border_resize.Axis) i32 {
    const border = 2 * @max(0, ctx.cfg.border.width);
    return switch (axis) {
        .horizontal => ctx.cfg.resize.min_width + border,
        .vertical => ctx.cfg.resize.min_height + border + @as(i32,
            if (!ctx.cfg.title_bar) 0 else if (ctx.cfg.tabs.enabled) tab_bar.height else decoration_zig.height),
    };
}


/// The resize of the column of this tiled window from its `edges`, with the
/// layout and its `mfact` now. null: the layout has no columns, or the edges
/// do not face the next column. Refer to border_resize.zig.
pub fn column_plan(self: *Self, edges: ResizeDirection) ?struct {
    layout: Layout.Type,
    plan: border_resize.Plan,
    mfact: f32,
} {
    const output = self.output orelse return null;

    // The place of this window in the tiled windows, in the order of the
    // layouts.
    var index: ?i32 = null;
    var count: i32 = 0;
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |window| {
        if (!window.is_visible_in(output) or window.floating) continue;
        if (window == self) index = count;
        count += 1;
    }
    const i = index orelse return null;

    const width = output.exclusive_width();
    const height = output.exclusive_height();
    switch (output.current_layout()) {
        .tile => |tile| {
            // The same space as layout/tile.zig.
            const gap = Layout.outer_gap(tile.outer_gap, @intCast(count));
            const usable = @max(0, switch (tile.master_location) {
                .left, .right => width,
                .top, .bottom => height,
            } - 2 * gap);
            const column_gap = @min(@max(0, tile.inner_gap), usable);
            const plan = border_resize.tile(tile.master_location, i < tile.nmaster, count > tile.nmaster, edges, usable - column_gap, min_column(switch (tile.master_location) {
                .left, .right => .horizontal,
                .top, .bottom => .vertical,
            })) orelse return null;
            return .{ .layout = .tile, .plan = plan, .mfact = tile.mfact };
        },
        .deck => |deck| {
            // The same space as layout/deck.zig.
            const gap = Layout.outer_gap(deck.outer_gap, @intCast(count));
            const usable = @max(0, switch (deck.master_location) {
                .left, .right => width,
                .top, .bottom => height,
            } - 2 * gap);
            // Each column also has half of the gap.
            const plan = border_resize.tile(deck.master_location, i < deck.nmaster, count > deck.nmaster, edges, usable, min_column(switch (deck.master_location) {
                .left, .right => .horizontal,
                .top, .bottom => .vertical,
            }) + @divFloor(@max(0, deck.inner_gap), 2)) orelse return null;
            return .{ .layout = .deck, .plan = plan, .mfact = deck.mfact };
        },
        else => return null,
    }
}


/// Set the `mfact` of the layout of a column resize. The layout of the
/// output can change during the resize: then nothing changes.
pub fn set_column_mfact(self: *Self, layout: Layout.Type, mfact: f32) void {
    const output = self.output orelse return;
    switch (output.current_layout()) {
        inline .tile, .deck => |current, tag| {
            if (tag == layout) current.mfact = mfact;
        },
        else => {},
    }
}


/// True when the layout of its output places the window: it has an output
/// and it is not floating.
pub fn managed_by_layout(self: *const Self) bool {
    return self.output != null and !self.floating;
}


pub fn is_visible(self: *Self) bool {
    if (self.output) |output| {
        return (
            self.sticky or
            (self.tag & output.tag) != 0
        ) and self.swallowed_by == null and self.shows_in_host();
    }
    return false;
}


pub fn is_visible_in(self: *Self, output: *Output) bool {
    if (self.output == null) return false;

    if (self.output.? != output) return false;

    return (
        self.sticky
        or (self.tag & output.tag) != 0
    ) and self.swallowed_by == null and self.shows_in_host();
}


/// True when the window is the window of its host window in the layout
/// (the active tab of its focused pane, HW17), or in no host window. The
/// other tabs are hidden, or show in their panes (`shows_as_pane`): the
/// layouts and the focus skip them. Refer to host.zig.
pub fn shows_in_host(self: *const Self) bool {
    const host = self.host orelse return true;
    return host.active_window() == self;
}


/// True when the window shows in its pane: the active tab of a pane of a
/// host window with panes, not the window of the host window in the layout
/// (HW14). The render shows it at its pane, on the tags of the host
/// window; the layouts and the focus skip it.
pub fn shows_as_pane(self: *Self) bool {
    const host = self.host orelse return false;
    if (host.tree.* == .pane) return false;
    if (host.active_window() == self) return false;
    if (host.pane_active(self) != self) return false;
    const output = self.output orelse return false;
    return (self.sticky or (self.tag & output.tag) != 0) and self.swallowed_by == null;
}


/// The values of the window for tabs.hosted: is the window in a host window.
fn host_candidate(self: *const Self) tabs_zig.Candidate {
    return .{
        .ssd = !self.uses_csd() and ctx.cfg.title_bar,
        .sandbox = self.sandbox_has_label and self.sandbox_name != null,
        .on_host = self.sandbox_host,
        .warning = self.sandbox_warning != null,
    };
}


/// The cgroup of the window for a host window: the name of its sandbox, or
/// tabs.host_key for a window of the host (HW1). null: the window cannot be
/// in a host window.
pub fn host_key(self: *const Self) ?[]const u8 {
    if (!ctx.cfg.tabs.enabled) return null;
    if (!tabs_zig.hosted(self.host_candidate())) return null;
    return if (self.sandbox_host) tabs_zig.host_key else self.sandbox_name;
}


/// How a window gets its host window. Refer to host.zig.
pub const HostMode = enum {
    /// A new window, or a window on new tags or on another output: the
    /// host window of its sandbox there that had the focus last, else a
    /// host window of its own.
    join,
    /// A host window of its own: a window that the user took out of a host
    /// window, or that changed its floating state.
    own,
};


/// The host window of the window after a change: the window leaves its host
/// window when it cannot be in one, and gets one when it can.
pub fn update_host(self: *Self, mode: HostMode) void {
    const key = self.host_key() orelse return self.leave_host();
    if (self.host) |host| {
        if (tabs_zig.can_merge(host.key, key)) return;
        // The key of the window changed: its sandbox came after a read that
        // put it on the host (the security context after the pid). It
        // leaves the host window of the host and joins one of its key.
        log.debug("<{*}> key {s}, was in {*} ({s})", .{ self, key, host, host.key });
        self.leave_host();
    }
    const host = (if (mode == .join) Host.find_for(self, key) else null)
        orelse Host.create(key) catch |err| {
            log.err("<{*}> host window failed: {}", .{ self, err });
            return;
        };
    host.add(self, null);
}


/// The window leaves its host window. The next tab shows, and keeps a
/// maximized host window maximized; the window is not maximized (HW20).
/// Refer to host.zig.
pub fn leave_host(self: *Self) void {
    const host = self.host orelse return;
    _ = host.remove(self);
    self.toggle_maximize(false);
}


/// The window leaves its host window and gets one of its own, next to the
/// one it left in the layout (the action tab_detach).
pub fn detach_tab(self: *Self) void {
    const host = self.host orelse return;
    if (host.tab_count() < 2) return;
    log.debug("<{*}> detach from {*}", .{ self, host });
    self.leave_host();
    self.update_host(.own);
    ctx.focus(self, true);
    ctx.manage_dirty(@src());
}


/// The window becomes a tab of the next (`.forward`) or the previous host
/// window of its sandbox in the layout, after the active tab (the action
/// tab_attach). Nothing without such a host window.
pub fn attach_tab(self: *Self, direction: types.Direction) void {
    const key = self.host_key() orelse return;
    const output = self.output orelse return;
    var candidate: ?*Host = null;
    // The host windows in the layout order, from this window around the
    // end: the first one after it, or the last one before it.
    var passed = false;
    var it = ctx.windows.safeIterator(.forward);
    while (it.next()) |w| {
        if (w == self) {
            passed = true;
            continue;
        }
        const host = w.host orelse continue;
        if (host == self.host or !w.is_visible_in(output) or !tabs_zig.can_merge(host.key, key)) continue;
        // A host window is tiled or floating with all its tabs.
        if (w.floating != self.floating) continue;
        switch (direction) {
            .forward => if (passed) {
                candidate = host;
                break;
            } else if (candidate == null) {
                candidate = host;
            },
            .reverse => if (!passed) {
                candidate = host;
            } else if (candidate == null) {
                candidate = host;
                break;
            },
        }
    }
    const host = candidate orelse return;
    log.debug("<{*}> attach to {*}", .{ self, host });
    host.add(self, null);
    ctx.focus(self, true);
    ctx.manage_dirty(@src());
}


/// The pointer that moves this tab along the tab bar is at `x` in the
/// coordinates of the compositor: the tab goes to the gap under the
/// pointer. Refer to host.zig.
pub fn drag_tab(self: *Self, x: i32) void {
    if (comptime !build_options.bar_enabled) return;
    const host = self.host orelse return;
    const area = self.title_bar_area() orelse return;
    const title_bar = &(self.title_bar orelse return);
    const index = title_bar.drop_index(x - area.x) orelse return;
    host.move(self, index);
}


pub fn toggle_swallow(self: *Self) void {
    log.debug("<{*}> toggle swallow", .{ self });

    if (self.swallowing != null) {
        self.unswallow();
    } else {
        self.try_swallow();
    }
}


pub fn handle_events(self: *Self) void {
    defer self.unhandled_events.clearRetainingCapacity();

    for (self.unhandled_events.items) |event| {
        log.debug("<{*}> handle event: {s}", .{ self, @tagName(event) });

        switch (event) {
            .init => {
                log.debug("<{*}> managing new window", .{ self });

                if (self.parent) |parent| {
                    // Context.zig puts a new window on the current output of
                    // kwm. That output can be different from the output of the
                    // parent. Example: send_to_output moves the parent, and
                    // the current output does not change. Thus move a child
                    // window to the output and the tags of its parent. If not,
                    // a modal dialog can be on an output that the user does
                    // not look at, and the parent ignores all input.
                    // In a debug log, the child has two "set output to" lines.
                    if (parent.output) |output| {
                        self.set_output(output, false);
                        self.set_tag(child_zig.tag(parent.tag, parent.sticky, output.tag));
                        // Context.focus() of the new window set the former
                        // output as the current output. focused_window() finds
                        // windows only on the current output. Thus focus the
                        // window again. If not, the window gets no keyboard
                        // focus.
                        ctx.focus(self, true);
                    }
                    self.toggle_floating(true);
                }

                self.apply_rules();

                switch (self.maximize_state.init(self.workspace_place())) {
                    .none, .unmaximize => {},
                    .maximize => {
                        log.debug("<{*}> maximized at start", .{ self });
                        self.maximize = true;
                    },
                    .tile => {
                        log.debug("<{*}> maximized at start: tiled", .{ self });
                        self.toggle_floating(false);
                    },
                }

                if (!self.managed_by_layout()) {
                    if (self.width > 0 and self.height > 0) {
                        self.center();
                    } else {
                        self.geometry_undefined = true;
                    }
                }

                if (self.is_terminal) {
                    ctx.register_terminal(self);
                }

                if (ctx.cfg.auto_swallow) {
                    self.try_swallow();
                }
            },
            .fullscreen => |data| {
                log.debug("<{*}> managing fullscreen: {*}", .{ self, data });

                var fullscreen_output: ?*Output = null;

                switch (self.fullscreen) {
                    .none => {
                        self.rwm_window.informFullscreen();
                        if (data) |output| {
                            fullscreen_output = output;
                        } else {
                            log.debug("<{*}> fullscreen on window", .{ self });

                            self.fullscreen = .window;
                        }
                    },
                    .window => {
                        if (data) |output| {
                            fullscreen_output = output;
                        }
                    },
                    .output => |original_output| {
                        if (data) |output| {
                            if (output != original_output) {
                                log.debug("<{*}> fullscreen move from {*} to {*}", .{ self, original_output, output });

                                fullscreen_output = output;
                                self.rwm_window.exitFullscreen();
                            }
                        }
                    }
                }

                if (fullscreen_output) |output| {
                    log.debug("<{*}> fullscreen on {*}", .{ self, output });

                    self.rwm_window.fullscreen(output.rwm_output);
                    self.fullscreen = .{ .output = output };
                }
            },
            .unfullscreen => {
                log.debug("<{*}> managing unfullscreen", .{ self });

                switch (self.fullscreen) {
                    .none => {
                        log.warn("<{*}> unfullscreen while window is not fullscreen", .{ self });
                    },
                    .window => {
                        self.rwm_window.informNotFullscreen();
                    },
                    .output => {
                        self.rwm_window.informNotFullscreen();
                        self.rwm_window.exitFullscreen();
                    }
                }
                self.fullscreen = .none;
            },
            .maximize => |flag| {
                log.debug("<{*}> managing maximize: {}", .{ self, flag });

                // manage() tells the client, after the layout.
                self.maximize = flag;
            },
            .move => |state| {
                log.debug("<{*}> managing move, state: {s}", .{ self, @tagName(state) });

                switch (state) {
                    .start => |data| {
                        // No operation while one runs: river ignores it.
                        if (data.seat.op_start(self, .move)) self.operator = .{
                            .move = .{
                                .start_x = self.x,
                                .start_y = self.y,
                                .start_width = self.width,
                                .start_height = self.height,
                                .pointer_x = data.seat.pointer_position.x,
                                .pointer_y = data.seat.pointer_position.y,
                                // A maximized window moved by the bar, and
                                // a host window whose tabs the bar shows,
                                // also stay in their place until the distance.
                                .tiled = self.managed_by_layout() or (data.from_bar and (self.maximize or data.bar_tabs)),
                                .detach = data.from_bar,
                                .full = drag_zig.detach_full(self.maximize, self.fills_output(), data.bar_tabs),
                                .tab = data.tab,
                                .from_bar = data.from_bar,
                                .bar_tabs = data.bar_tabs,
                                .from_pane = if (data.tab and self.host != null) (if (self.host.?.pane_of(self)) |p| p.id else 0) else 0,
                                .seat = data.seat,
                            },
                        };
                    },
                    .stop => {
                        switch (self.operator) {
                            .move => |op_data| {
                                op_data.seat.op_end();
                            },
                            else => log.warn("<{*}> stop without an operation", .{ self }),
                        }
                        self.operator = .none;
                    }
                }
            },
            .band => |state| {
                log.debug("<{*}> managing a drag of a band, state: {s}", .{ self, @tagName(state) });

                switch (state) {
                    .start => |data| if (self.host) |host| {
                        const band = data.band;
                        if (data.seat.op_start(self, .{ .resize = if (band.layout == .horizontal)
                            .{ .horizontal = .forward, .vertical = null }
                        else
                            .{ .horizontal = null, .vertical = .forward } })) {
                            self.operator = .{
                                .pane_ratio = .{
                                    .host = host,
                                    .split_id = band.split.id(),
                                    .box = band.box,
                                    .layout = band.layout,
                                    .pointer_x = data.seat.pointer_position.x,
                                    .pointer_y = data.seat.pointer_position.y,
                                    .seat = data.seat,
                                },
                            };
                        }
                    },
                    .stop => {
                        switch (self.operator) {
                            .pane_ratio => |op_data| op_data.seat.op_end(),
                            else => log.warn("<{*}> stop without an operation", .{ self }),
                        }
                        self.operator = .none;
                    },
                }
            },
            .resize => |state| {
                log.debug("<{*}> managing resize, state: {s}", .{ self, @tagName(state) });

                switch (state) {
                    .start => |data| if (self.managed_by_layout()) {
                        // A tiled window resizes its column, or does not
                        // resize. Refer to border_resize.zig.
                        if (self.column_plan(data.direction)) |column| {
                            if (data.seat.op_start(self, .{ .resize = column.plan.direction() })) {
                                self.rwm_window.informResizeStart();
                                self.operator = .{
                                    .column_resize = .{
                                        .layout = column.layout,
                                        .plan = column.plan,
                                        .start_mfact = column.mfact,
                                        .seat = data.seat,
                                    },
                                };
                            }
                        }
                    } else if (border_resize.resizable(data.direction, self.size_hint)) |direction| {
                        // Only the edges that the client lets move.
                        if (data.seat.op_start(self, .{ .resize = direction })) {
                            self.rwm_window.informResizeStart();
                            self.operator = .{
                                .resize = .{
                                    .start_x = self.x,
                                    .start_y = self.y,
                                    .start_width = self.width,
                                    .start_height = self.height,
                                    .direction = direction,
                                    .seat = data.seat,
                                },
                            };
                        }
                    },
                    .stop => {
                        switch (self.operator) {
                            inline .resize, .column_resize => |op_data| {
                                op_data.seat.op_end();
                                self.rwm_window.informResizeEnd();
                            },
                            else => log.warn("<{*}> stop without an operation", .{ self }),
                        }
                        self.operator = .none;
                    }
                }
            },
        }
    }

    if (self.floating_changed) {
        self.floating_changed = false;
        if (self.floating) {
            self.rwm_window.setTiled(.{});
        } else {
            self.rwm_window.setTiled(.{
                .top = true,
                .bottom = true,
                .left = true,
                .right = true,
            });
        }
    }
}


pub fn apply_rules(self: *Self) void {
    log.debug("<{*}> apply rules", .{ self });

    for (ctx.cfg.window_rules) |rule| {
        if (rule.match(self.app_id, self.title)) {
            self.apply_rule(&rule);
            break;
        }
    }
}


/// The sandbox of the window, when river gave its pid: the window can join a
/// host window. Call it in a manage sequence, before the layouts.
pub fn prepare_sandbox(self: *Self) void {
    if (self.sandbox_pending) {
        self.sandbox_pending = false;
        self.read_sandbox();
    }
}


pub fn manage(self: *Self) void {
    log.debug("<{*}> managing, propose dimensions: (width: {}, height: {})", .{ self, self.width, self.height });

    self.sync_maximized();
    self.sync_capabilities();
    self.sync_decoration();

    if (comptime build_options.bar_enabled) {
        if (self.title_bar) |*title_bar| {
            if (title_bar.close_requested) {
                title_bar.close_requested = false;
                self.close_button();
            }
            // A click on a tab: its window shows and gets the focus.
            if (title_bar.activate_requested) |window| {
                title_bar.activate_requested = null;
                ctx.focus(window, true);
            }
        }
    }

    // A hidden tab keeps the geometry of the active tab of its pane (the
    // place of the host window, and the place of the pane), so it shows at
    // its size at once. Refer to host.zig.
    if (self.host) |host| if (host.pane_active(self)) |active| if (active != self) {
        self.unbound_move(active.x, active.y);
        self.unbound_resize(active.width, active.height);
        self.geometry_undefined = active.geometry_undefined;
        self.pane_rect = active.pane_rect;
        self.pane_top = active.pane_top;
    };

    if (self.geometry_undefined) {
        self.rwm_window.proposeDimensions(0, 0);
        return;
    }

    const width, const height = blk: {
        var width = self.width;
        var height = self.height;
        if (self.pane_rect) |r| {
            // The pane of the window, in a host window with panes (HW15).
            width = r.w;
            height = r.h;
        } else if (self.maximize) {
            if (self.output) |output| {

                width = output.exclusive_width() - 2*self.maximize_border();
                height = output.exclusive_height() - 2*self.maximize_border();
            }
        }
        if (self.swallowing_border != null) {
            if (self.managed_by_layout()) {
                width = @max(width - 2*ctx.cfg.border.width, self.min_width);
                height = @max(height - 2*ctx.cfg.border.width, self.min_height);
            }
        }
        const margin = self.csd_margin();
        if (margin > 0) {
            width = @max(width - 2*margin, self.min_width);
            height = @max(height - 2*margin, self.min_height);
        }
        // A tiled window keeps the top of its place for its title bar.
        const inset = self.title_inset();
        if (inset > 0) {
            height = @max(height - inset, self.min_height);
        }
        break :blk .{ width, height };
    };

    self.rwm_window.proposeDimensions(width, height);
}


pub fn render(self: *Self) void {
    defer self.hidden = false;

    // The place where the window shows: its pane in a host window with
    // panes, else its geometry (HW15).
    const s = self.shown();
    if (
        self.hidden
        or self.output == null
        or self.geometry_undefined
        or s.x - ctx.cfg.border.width >= self.output.?.width
        or s.x + s.width + ctx.cfg.border.width <= 0
        or s.y - ctx.cfg.border.width >= self.output.?.height
        or s.y + s.height + ctx.cfg.border.width <= 0
    ) {
        if (!self.hidden and !self.geometry_undefined)
            log.debug("<{*}> out of range, hide", .{ self });
        if (self.geometry_undefined)
            log.debug("<{*}> geometry undefined, hidden", .{ self });
        if (self.output == null)
            log.debug("<{*}> has no output, hide", .{ self });
        self.rwm_window.hide();
        return;
    }

    self.render_raised_border();
    self.render_title_bar();
    self.render_sandbox_label();

    var offset_x: i32 = 0;
    var offset_y: i32 = 0;
    const output_x = self.output.?.exclusive_x();
    const output_y = self.output.?.exclusive_y();

    if (self.swallowing_border) |*border| {
        border.render(ctx.cfg.border.color.swallowing);
        if (self.managed_by_layout()) {
            offset_x += ctx.cfg.border.width;
            offset_y += ctx.cfg.border.width;
        }
    }

    if (self.maximize and !self.in_pane()) {
        log.debug("<{*}> rendering maximize", .{ self });
        offset_x += self.maximize_border();
        offset_y += self.maximize_border();
        self.rwm_window_node.setPosition(output_x + offset_x, output_y + offset_y);
        self.rwm_window.show();
        self.render_bands(offset_x, offset_y);
        return;
    }

    offset_x += self.csd_margin();
    offset_y += self.csd_margin() + self.title_inset();

    log.debug("<{*}> rendering to (x: {}, y: {})", .{ self, s.x, s.y });

    self.rwm_window_node.setPosition(
        output_x + s.x + offset_x,
        output_y + s.y + offset_y
    );
    self.render_bands(s.x + offset_x, s.y + offset_y);

    var left = s.x - ctx.cfg.border.width;
    var right = s.x + s.width + ctx.cfg.border.width;
    var top = s.y - ctx.cfg.border.width - self.title_above();
    var bottom = s.y + s.height + ctx.cfg.border.width;
    // A collapsed window with a title bar shows no contents: the content clip
    // box does not meet the clip box below, thus river hides the contents.
    // The border below the title bar then shows.
    const hide_content = self.collapsed and self.has_title_bar();
    if (hide_content != self.content_hidden) {
        self.content_hidden = hide_content;
        if (hide_content) {
            self.rwm_window.setContentClipBox(0, 2 * ctx.cfg.border.width + 1, 1, 1);
        } else {
            self.rwm_window.setContentClipBox(0, 0, 0, 0);
        }
    }

    if (self.collapsed) {
        // Only the border above the window and the title bar (or the top of
        // the window for a client that draws its own title bar), and for the
        // last window of the deck also the border below the title bar.
        const border = ctx.cfg.border.width;
        self.rwm_window.setClipBox(
            -offset_x - border,
            -offset_y - border,
            s.width + 2 * border,
            self.title_height() + border + if (self.collapsed_bottom) border else 0,
        );
        self.clip_state = .cliped;
    } else if (
        left < 0
        or top < 0
        or right > self.output.?.exclusive_width()
        or bottom > self.output.?.exclusive_height()
    ) {
        // The coordinates are relative to the exclusive area. Clip to the
        // exclusive area on all sides, thus a window does not cover the bar.
        left = @max(left, 0);
        right = @min(right, self.output.?.exclusive_width());
        top = @max(top, 0);
        bottom = @min(bottom, self.output.?.exclusive_height());
        self.rwm_window.setClipBox(left-s.x-offset_x, top-s.y-offset_y, right-left, bottom-top);
        self.clip_state = .cliped;
    } else if (self.clip_state != .normal){
        self.rwm_window.setClipBox(0, 0, 0, 0);
        self.clip_state = .normal;
    }

    self.rwm_window.show();
}


pub fn hide(self: *Self) void {
    log.debug("<{*}> hide", .{ self });

    self.hidden = true;
}


/// The bands between the panes of the host window of the window, as its
/// decorations, when it is the window of the host window in the layout;
/// (`node_x`, `node_y`) is its client in the exclusive area. Refer to
/// host.zig.
fn render_bands(self: *Self, node_x: i32, node_y: i32) void {
    const host = self.host orelse return;
    if (host.active_window() == self) {
        host.render_bands(self, node_x, node_y);
    } else if (host.band_owner == self) {
        host.remove_bands();
    }
}


fn set_appid(self: *Self, app_id: ?[]const u8) void {
    if (self.app_id) |appid| {
        ctx.gpa.free(appid);
        self.app_id = null;
    }
    if (app_id) |appid| {
        self.app_id = ctx.gpa.dupe(u8, appid) catch return;
    }

    // The bar shows the icon of the program before the title.
    if (comptime build_options.bar_enabled) {
        if (self.output) |output| output.bar.damage(.title);
    }
}


fn set_title(self: *Self, title: ?[]const u8) void {
    if (self.title) |tt| {
        ctx.gpa.free(tt);
        self.title = null;
    }
    if (title) |tt| {
        self.title = ctx.gpa.dupe(u8, tt) catch return;
    }
}


pub fn center(self: *Self) void {
    if (self.output) |output| {
        const position = floating_zig.center(
            self.width,
            self.height,
            output.exclusive_width(),
            output.exclusive_height(),
        );
        self.x = position.x;
        self.y = position.y;
        // A window as tall as the area: its title bar would be under the
        // bar.
        self.show_title_bar();
    }
}


fn append_event(self: *Self, event: Event) void {
    log.debug("<{*}> append event: {s}", .{ self, @tagName(event) });

    self.unhandled_events.append(ctx.gpa, event) catch |err| {
        log.err("<{*}> append event {s} failed: {}", .{ self, @tagName(event), err });
        return;
    };
}


fn try_swallow(self: *Self) void {
    log.debug("<{*}> try swallow", .{ self });

    if (!self.disable_swallow and self.pid != 0) {
        var pid = self.pid;
        var ppid: i32 = undefined;
        while (true) {
            ppid = utils.parent_pid(ctx.io, pid);
            if (ppid == 0 or ppid == 1) break;

            if (ctx.find_terminal(ppid)) |term| {
                self.swallow(term);
                break;
            }

            pid = ppid;
        }
    }

}


fn swallow(self: *Self, window: *Self) void {
    if (self == window) return;

    if (self.swallowing != null or window.swallowed_by != null) return;

    if (!window.is_visible()) return;

    log.debug("<{*}> swallowing {*}", .{ self, window });

    self.swallowing = window;

    self.tag = window.tag;
    self.scroller_x = window.scroller_x;
    if (self.floating == window.floating) {
        self.x = window.x;
        self.y = window.y;
        self.width = window.width;
        self.height = window.height;
        self.geometry_undefined = false;
    }

    self.link.remove();
    window.link.insert(&self.link);
    self.flink.remove();
    window.flink.insert(&self.flink);

    window.output = self.output;
    window.swallowed_by = self;
    switch (window.fullscreen) {
        .none, .window => {},
        .output => {
            window.prepare_unfullscreen();
        }
    }

    self.swallowing_border = @as(CustomBorder, undefined);
    self.swallowing_border.?.init(self) catch |err| {
        self.swallowing_border = null;
        log.err("<{*}> init custom decoration failed: {}", .{ self, err });
        return;
    };
}


fn unswallow(self: *Self) void {
    if (self.swallowing) |window| {
        defer self.swallowing = null;

        log.debug("<{*}> unswallowing {*}", .{ self, window });

        window.swallowed_by = null;
        window.output = self.output;
        window.tag = self.tag;

        window.link.remove();
        self.link.insert(&window.link);
        window.flink.remove();
        self.flink.insert(&window.flink);
    }

    if (self.swallowing_border) |*border| {
        border.deinit();
        self.swallowing_border = null;
    }
}


fn apply_rule(self: *Self, rule: *const config.WindowRule) void {
    if (rule.tag) |tag| self.set_tag(tag);
    if (rule.output) |output_pattern| {
        {
            var it = ctx.outputs.safeIterator(.forward);
            while (it.next()) |output| {
                if (output_pattern.is_match(output.name)) {
                    self.set_output(output, true);
                    break;
                }
            }
        }
    }
    if (rule.floating) |floating| self.toggle_floating(floating);
    if (rule.sticky) |sticky| {
        if (sticky != self.sticky) self.toggle_sticky();
    }
    if (rule.dimension) |dimension| self.resize(dimension.width, dimension.height);
    if (rule.decoration) |decoration| self.decoration = decoration;
    if (rule.is_terminal) |is_terminal| self.is_terminal = is_terminal;
    if (rule.disable_swallow) |disable_swallow| self.disable_swallow = disable_swallow;
    if (rule.scroller_mfact) |scroller_mfact| self.scroller_mfact = scroller_mfact;
    if (rule.attach_mode) |mode| {
        self.link.remove(); self.link.init();
        self.flink.remove(); self.flink.init();
        ctx.attach_window(self, mode);
        ctx.focus(self, true);
    }
}


fn rwm_window_listener(rwm_window: *river.WindowV1, event: river.WindowV1.Event, window: *Self) void {
    std.debug.assert(rwm_window == window.rwm_window);

    switch (event) {
        .app_id => |data| {
            const app_id = data.app_id orelse return;

            log.debug("<{*}> app_id: {s}", .{ window, app_id });

            window.set_appid(mem.span(app_id));
        },
        .title => |data| {
            const title = data.title orelse return;

            log.debug("<{*}> title: {s}", .{ window, title });

            window.set_title(mem.span(title));
        },
        .closed => {
            log.debug("<{*}> closed", .{ window });

            ctx.window_closing(window);
            window.destroy();
        },
        .decoration_hint => |data| {
            log.debug("<{*}> decoration hint: {s}", .{ window, @tagName(data.hint) });

            window.decoration_hint = data.hint;
        },
        .dimensions => |data| {
            log.debug("<{*}> dimensions: ({}, {})", .{ window, data.width, data.height });

            window.content_width = data.width;

            // A floating window takes the size of its client. Not a window
            // in a pane of a host window with panes (HW15): its client has
            // the size of its pane, and its geometry is the place of the
            // host window, which the panes divide; the size of the pane as
            // the place would halve the host window in each manage
            // sequence.
            if (
                window.geometry_undefined
                or (!window.managed_by_layout() and window.fullscreen != .output and !window.maximize and !window.in_pane())
            ) {
                if (window.output == null) {
                    window.unbound_resize(data.width, data.height);
                } else {
                    window.resize(data.width, data.height);
                }
                if (window.geometry_undefined) {
                    window.geometry_undefined = false;
                    window.center();
                    // Seat.try_focus does not focus a window without a
                    // geometry. This event comes in a render sequence. Thus
                    // request a manage sequence to focus the window. If not,
                    // the title bar shows the focus, but river does not
                    // give the keyboard to the window.
                    ctx.manage_dirty(@src());
                }
            }
        },
        .dimensions_hint => |data| {
            log.debug(
                "<{*}> dimensions hint: (-width/+width: {}/{}, -height/+height: {}/{})",
                .{ window, data.min_width, data.max_width, data.min_height, data.max_height },
            );

            window.min_width = @max(window.min_width, data.min_width);
            window.min_height = @max(window.min_height, data.min_height);
            window.size_hint = .{
                .min_width = data.min_width,
                .max_width = data.max_width,
                .min_height = data.min_height,
                .max_height = data.max_height,
            };

            // make small fixed-zise child windows to be floating, for
            // software doesn't use xdg_toplevel.set_parent
            const is_fixed = data.max_width > 0 and data.max_height > 0 and
                             data.max_width == data.min_width and
                             data.max_height == data.min_height;
            const is_small = data.max_width > 0 and data.max_height > 0 and
                             data.max_width < 600 and data.max_height < 400;

            if ((is_fixed or is_small) and !window.floating) {
                log.debug("<{*}> auto-floating fixed/small window ({}x{}-{}x{})",
                    .{ window, data.min_width, data.min_height, data.max_width, data.max_height });

                window.toggle_floating(true);
                window.unbound_resize(0, 0);
                window.geometry_undefined = true;
            }
        },
        .fullscreen_requested => |data| {
            var output: ?*Output = undefined;
            if (data.output) |rwm_output| {
                output = @ptrCast(@alignCast(river.OutputV1.getUserData(rwm_output)));
            } else {
                output = window.output;
            }

            log.debug("<{*}> fullscreen requested: {*}", .{ window, output });

            window.prepare_fullscreen(output);
        },
        .exit_fullscreen_requested => {
            log.debug("<{*}> exit fullscreen requested", .{ window });

            window.prepare_unfullscreen();
        },
        .maximize_requested => {
            log.debug("<{*}> maximize requested", .{ window });

            window.apply_maximize_action(window.maximize_state.request(true, window.workspace_place()));
        },
        .unmaximize_requested => {
            log.debug("<{*}> unmaximize requested", .{ window });

            window.apply_maximize_action(window.maximize_state.request(false, window.workspace_place()));
        },
        .minimize_requested => {
            log.debug("<{*}> minimize requested", .{ window });
        },
        .parent => |data| {
            const parent_rwm_window = data.parent orelse return;
            const parent_window: *Self = @ptrCast(@alignCast(
                river.WindowV1.getUserData(parent_rwm_window),
            ));

            log.debug("<{*}> parent: {*} (of {*})", .{ window, parent_rwm_window, parent_window });

            window.parent = parent_window;
        },
        .pointer_move_requested => |data| {
            log.debug("<{*}> pointer move requested: {*}", .{ window, data.seat });

            // A client that draws its own title bar asks for the move. A
            // tiled window becomes floating after a distance (drag.zig).
            if (!decoration_zig.drag_moves(.{
                .floating = !window.managed_by_layout(),
                .maximized = window.maximize,
                .fullscreen = window.fullscreen != .none,
                .title = true,
                .tiled_moves = ctx.cfg.drag.float_distance != null,
            })) return;

            if (data.seat) |rwm_seat| {
                const seat: *Seat = @ptrCast(
                    @alignCast(river.SeatV1.getUserData(rwm_seat))
                );
                window.prepare_move(.{ .start = .{ .seat = seat } });
            }

        },
        .pointer_resize_requested => |data| {
            log.debug("<{*}> pointer resize requested: {*}", .{ window, data.seat });

            const direction: ResizeDirection = .{
                .horizontal = if (data.edges.right) .forward else (if (data.edges.left) .reverse else null),
                .vertical = if (data.edges.bottom) .forward else (if (data.edges.top) .reverse else null),
            };
            // A tiled window resizes its column, from the edge that faces
            // the next column. Refer to border_resize.zig.
            if (window.managed_by_layout() and window.column_plan(direction) == null) return;

            if (data.seat) |rwm_seat| {
                const seat: *Seat = @ptrCast(
                    @alignCast(river.SeatV1.getUserData(rwm_seat))
                );
                window.prepare_resize(.{
                    .start = .{
                        .seat = seat,
                        .direction = direction,
                    }
                });
            }
        },
        .show_window_menu_requested => |data| {
            log.debug("<{*}> show window menu requested: (x: {}, y: {})", .{ window, data.x, data.y });
        },
        .unreliable_pid => |data| {
            log.debug("<{*}> unreliable pid: {}", .{ window, data.unreliable_pid });

            window.pid = data.unreliable_pid;
            // The security context comes after this event. kwm verifies the
            // sandbox in the next manage sequence.
            window.sandbox_pending = true;
        },
        .presentation_hint => |data| {
            log.debug("<{*}> presentation_hint: {s}", .{ window, @tagName(data.hint) });
        },
        .identifier => |data| {
            log.debug("<{*}> identifier: {s}", .{ window, data.identifier });
        }
    }
}
