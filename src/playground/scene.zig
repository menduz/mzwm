//! The scene of the playground: the windows (with their tabs, or a tree of
//! panes) and the notifications, and its JSON (the text box of the page and
//! the presets). The windows of one sandbox are host windows with tabs, as in
//! kwm (host.zig); the panes are a proposal of the playground (split_tree.zig).
//!
//! The JSON of a window: `title app x y w h focused floating maximized
//! decorations sandbox content`; a host window has `tabs: [{title, app,
//! content}]` and `active`, or a `tree` of panes (`layout ratio left right`,
//! a pane with `tabs` and `active`) and `pane`, the focused one. `sandbox`:
//! `true` (the sandbox of the controls), a name, or `{"name", "color",
//! "warning", "info"}`. A notification: `app summary body urgency icon
//! progress actions sandbox timeout elapsed seen bg fg highlight
//! defaultAction`, or `{"more": N}`.
//!
//! The scene owns its memory in an arena; a change by the pointer allocates
//! in it. `zig build test` runs the tests below.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

const themerc = @import("../kwm/themerc.zig");


pub const Tab = struct {
    title: []const u8 = "",
    /// The app_id of the window: an icon, when the playground shows icons.
    app: ?[]const u8 = null,
    /// The lines of text in the client.
    content: []const []const u8 = &.{},
};


pub const Layout = enum { horizontal, vertical };


/// A pane: tabs, and the active one.
pub const Pane = struct {
    id: u32,
    tabs: std.ArrayListUnmanaged(Tab) = .empty,
    active: usize = 0,

    pub fn active_tab(self: *const Pane) Tab {
        if (self.tabs.items.len == 0) return .{};
        return self.tabs.items[@min(self.active, self.tabs.items.len - 1)];
    }
};


/// A split: two nodes side by side (`horizontal`: `left` at the left) or
/// one above the other (`vertical`: `left` above), `ratio` the share of
/// `left`.
pub const Split = struct {
    id: u32,
    layout: Layout,
    ratio: f64,
    left: *Node,
    right: *Node,
};


pub const Node = union(enum) {
    pane: Pane,
    split: Split,

    pub fn id(self: *const Node) u32 {
        return switch (self.*) {
            .pane => |p| p.id,
            .split => |s| s.id,
        };
    }
};


/// The sandbox of a window: the sandbox of the controls, or a named one.
pub const Sandbox = union(enum) {
    none,
    controls,
    named: Named,

    pub const Named = struct {
        name: []const u8,
        /// null: a color from the name.
        color: ?u32 = null,
        warning: bool = false,
        /// The lines of the tooltip of its tag. null: the lines of the
        /// playground.
        info: ?[]const []const u8 = null,
    };
};


pub const Decorations = enum { ssd, csd };


pub const Window = struct {
    id: u32,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 200,
    h: i32 = 100,
    focused: bool = false,
    floating: bool = false,
    /// The monocle layout, one window with smart_gaps, or maximized: no
    /// border and no title bar, the window fills the output below the bar.
    maximized: bool = false,
    decorations: Decorations = .ssd,
    sandbox: Sandbox = .none,
    tree: *Node,
    /// The index of the focused pane, among the leaves of the tree.
    pane: usize = 0,
};


pub const Urgency = enum { low, normal, critical };


pub const Notification = struct {
    /// The row "(N more)": only this field.
    more: ?i32 = null,
    app: ?[]const u8 = null,
    summary: ?[]const u8 = null,
    body: ?[]const u8 = null,
    urgency: Urgency = .normal,
    icon: bool = false,
    progress: ?i32 = null,
    actions: []const []const u8 = &.{},
    /// The notification comes from the sandbox of the controls.
    sandbox: bool = false,
    /// Milliseconds. 0: no timeout.
    timeout: i64 = 0,
    elapsed: i64 = 0,
    seen: bool = false,
    default_action: bool = false,
    bg: ?u32 = null,
    fg: ?u32 = null,
    highlight: ?u32 = null,
};


pub const Scene = struct {
    arena: std.heap.ArenaAllocator,
    windows: std.ArrayListUnmanaged(*Window) = .empty,
    notifications: std.ArrayListUnmanaged(Notification) = .empty,
    next_id: u32 = 1,

    pub fn init(gpa: Allocator) Scene {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Scene) void {
        self.arena.deinit();
    }

    /// The allocator of the scene: for the changes of the pointer.
    pub fn allocator(self: *Scene) Allocator {
        return self.arena.allocator();
    }

    pub fn new_id(self: *Scene) u32 {
        defer self.next_id += 1;
        return self.next_id;
    }

    pub fn new_node(self: *Scene, node: Node) !*Node {
        const n = try self.allocator().create(Node);
        n.* = node;
        return n;
    }

    pub fn new_pane(self: *Scene, tabs: []const Tab, active: usize) !*Node {
        var pane: Pane = .{ .id = self.new_id() };
        try pane.tabs.appendSlice(self.allocator(), tabs);
        pane.active = if (tabs.len == 0) 0 else @min(active, tabs.len - 1);
        return self.new_node(.{ .pane = pane });
    }

    pub fn window_by_id(self: *const Scene, id: u32) ?*Window {
        for (self.windows.items) |w| if (w.id == id) return w;
        return null;
    }

    pub fn index_of(self: *const Scene, win: *Window) ?usize {
        for (self.windows.items, 0..) |w, i| if (w == win) return i;
        return null;
    }

    /// The panes of `node`, from the left or the top.
    pub fn leaves(node: *Node, out: *std.ArrayListUnmanaged(*Pane), gpa: Allocator) !void {
        switch (node.*) {
            .pane => |*p| try out.append(gpa, p),
            .split => |s| {
                try leaves(s.left, out, gpa);
                try leaves(s.right, out, gpa);
            },
        }
    }

    /// The pane with the id `id` in `node`.
    pub fn find_pane(node: *Node, id: u32) ?*Pane {
        switch (node.*) {
            .pane => |*p| return if (p.id == id) p else null,
            .split => |s| return find_pane(s.left, id) orelse find_pane(s.right, id),
        }
    }

    /// The node (a pane or a split) with the id `id` in `node`.
    pub fn find_node(node: *Node, id: u32) ?*Node {
        if (node.id() == id) return node;
        return switch (node.*) {
            .pane => null,
            .split => |s| find_node(s.left, id) orelse find_node(s.right, id),
        };
    }

    /// The count of panes of `node`.
    pub fn pane_count(node: *const Node) usize {
        return switch (node.*) {
            .pane => 1,
            .split => |s| pane_count(s.left) + pane_count(s.right),
        };
    }

    /// The count of tabs of all the panes of `node`.
    pub fn tab_count(node: *const Node) usize {
        return switch (node.*) {
            .pane => |p| p.tabs.items.len,
            .split => |s| tab_count(s.left) + tab_count(s.right),
        };
    }

    /// The pane `index` among the leaves of `node`, or the last one.
    pub fn pane_at(node: *Node, index: usize) *Pane {
        var i = index;
        return pane_at_inner(node, &i) orelse last_pane(node);
    }

    fn pane_at_inner(node: *Node, i: *usize) ?*Pane {
        switch (node.*) {
            .pane => |*p| {
                if (i.* == 0) return p;
                i.* -= 1;
                return null;
            },
            .split => |s| return pane_at_inner(s.left, i) orelse pane_at_inner(s.right, i),
        }
    }

    fn last_pane(node: *Node) *Pane {
        return switch (node.*) {
            .pane => |*p| p,
            .split => |s| last_pane(s.right),
        };
    }

    /// The index of the pane `pane` among the leaves of `node`.
    pub fn pane_index(node: *const Node, pane: *const Pane) ?usize {
        var i: usize = 0;
        return if (pane_index_inner(node, pane, &i)) i else null;
    }

    fn pane_index_inner(node: *const Node, pane: *const Pane, i: *usize) bool {
        switch (node.*) {
            .pane => |*p| {
                if (p == pane) return true;
                i.* += 1;
                return false;
            },
            .split => |s| return pane_index_inner(s.left, pane, i) or pane_index_inner(s.right, pane, i),
        }
    }

    /// The focused pane of `win`.
    pub fn focused_pane(win: *Window) *Pane {
        return pane_at(win.tree, win.pane);
    }

    /// The active tab of the focused pane: the window of kwm that shows.
    pub fn active_tab(win: *Window) Tab {
        return focused_pane(win).active_tab();
    }

    /// The pane `pane` of `win` has the focus. A pane that left: the index
    /// stays, clamped.
    pub fn set_focused_pane(win: *Window, pane: ?*const Pane) void {
        if (pane) |p| if (pane_index(win.tree, p)) |i| {
            win.pane = i;
            return;
        };
        win.pane = @min(win.pane, pane_count(win.tree) - 1);
    }

    /// The focus and the top of the stack: `win` is the last window.
    pub fn focus_window(self: *Scene, win: *Window) void {
        for (self.windows.items) |w| w.focused = w == win;
        if (self.index_of(win)) |i| {
            _ = self.windows.orderedRemove(i);
            self.windows.appendAssumeCapacity(win);
        }
    }

    pub fn remove_window(self: *Scene, win: *Window) void {
        const i = self.index_of(win) orelse return;
        _ = self.windows.orderedRemove(i);
        if (win.focused and self.windows.items.len > 0) {
            self.focus_window(self.windows.items[self.windows.items.len - 1]);
        }
    }

    pub fn add_window(self: *Scene, win: Window) !*Window {
        const w = try self.allocator().create(Window);
        w.* = win;
        try self.windows.append(self.allocator(), w);
        return w;
    }

    // The JSON.

    pub const ParseError = error{InvalidScene} || Allocator.Error;

    /// A scene from the JSON `text`. The text of an error is in `err_out`
    /// (a buffer of the caller), as a slice of it.
    pub fn parse(gpa: Allocator, text: []const u8, err_out: *[]const u8, err_buf: []u8) ParseError!Scene {
        var parsed = std.json.parseFromSlice(std.json.Value, gpa, text, .{}) catch |err| {
            err_out.* = std.fmt.bufPrint(err_buf, "JSON: {s}", .{@errorName(err)}) catch "JSON error";
            return error.InvalidScene;
        };
        defer parsed.deinit();
        var scene: Scene = .init(gpa);
        errdefer scene.deinit();
        scene.load(parsed.value) catch |err| {
            err_out.* = switch (err) {
                error.InvalidScene => "the scene is an object with windows and notifications",
                error.OutOfMemory => "out of memory",
            };
            return err;
        };
        return scene;
    }

    fn load(self: *Scene, root: std.json.Value) ParseError!void {
        if (root != .object) return error.InvalidScene;
        const a = self.allocator();
        if (root.object.get("windows")) |ws| if (ws == .array) {
            for (ws.array.items) |w| {
                if (w != .object) continue;
                const win = try self.add_window(.{ .id = self.new_id(), .tree = undefined });
                win.x = get_int(w, "x") orelse 0;
                win.y = get_int(w, "y") orelse 0;
                win.w = get_int(w, "w") orelse 200;
                win.h = get_int(w, "h") orelse 100;
                win.focused = get_bool(w, "focused");
                win.floating = get_bool(w, "floating");
                win.maximized = get_bool(w, "maximized");
                if (get_str(w, "decorations")) |d| win.decorations = if (mem.eql(u8, d, "csd")) .csd else .ssd;
                win.sandbox = try self.sandbox_of(w.object.get("sandbox"));
                win.tree = try self.node_of(w.object.get("tree") orelse w);
                const count = pane_count(win.tree);
                win.pane = @min(@as(usize, @intCast(@max(0, get_int(w, "pane") orelse 0))), count - 1);
            }
        };
        if (root.object.get("notifications")) |ns| if (ns == .array) {
            for (ns.array.items) |n| {
                if (n != .object) continue;
                var note: Notification = .{};
                if (get_int(n, "more")) |more| {
                    note.more = more;
                    try self.notifications.append(a, note);
                    continue;
                }
                note.app = try self.dupe_opt(get_str(n, "app"));
                note.summary = try self.dupe_opt(get_str(n, "summary"));
                note.body = try self.dupe_opt(get_str(n, "body"));
                if (get_str(n, "urgency")) |u| {
                    note.urgency = if (mem.eql(u8, u, "critical")) .critical else if (mem.eql(u8, u, "low")) .low else .normal;
                }
                note.icon = get_bool(n, "icon");
                note.progress = get_int(n, "progress");
                note.actions = try self.strings_of(n.object.get("actions"));
                note.sandbox = get_bool(n, "sandbox");
                note.timeout = get_int(n, "timeout") orelse 0;
                note.elapsed = get_int(n, "elapsed") orelse 0;
                note.seen = get_bool(n, "seen");
                note.default_action = get_bool(n, "defaultAction");
                note.bg = get_color(n, "bg");
                note.fg = get_color(n, "fg");
                note.highlight = get_color(n, "highlight");
                try self.notifications.append(a, note);
            }
        };
    }

    fn sandbox_of(self: *Scene, v: ?std.json.Value) !Sandbox {
        const value = v orelse return .none;
        switch (value) {
            .bool => |b| return if (b) .controls else .none,
            .string => |s| return .{ .named = .{ .name = try self.allocator().dupe(u8, s) } },
            .object => return .{ .named = .{
                .name = try self.allocator().dupe(u8, get_str(value, "name") orelse "?"),
                .color = get_color(value, "color"),
                .warning = get_bool(value, "warning"),
                .info = if (value.object.get("info")) |info| try self.strings_of(info) else null,
            } },
            else => return .none,
        }
    }

    /// A node from the JSON `v`: a split (`left` and `right`), or a pane
    /// with `tabs` (else one tab from `title`, `app` and `content`).
    fn node_of(self: *Scene, v: std.json.Value) ParseError!*Node {
        if (v != .object) return self.new_pane(&.{.{}}, 0);
        const o = v.object;
        if (o.get("left") != null and o.get("right") != null) {
            const ratio = get_float(v, "ratio") orelse 0.5;
            return self.new_node(.{ .split = .{
                .id = self.new_id(),
                .layout = if (get_str(v, "layout")) |l| (if (mem.eql(u8, l, "vertical")) Layout.vertical else .horizontal) else .horizontal,
                .ratio = std.math.clamp(ratio, 0.1, 0.9),
                .left = try self.node_of(o.get("left").?),
                .right = try self.node_of(o.get("right").?),
            } });
        }
        var tabs: std.ArrayListUnmanaged(Tab) = .empty;
        if (o.get("tabs")) |ts| if (ts == .array) {
            for (ts.array.items) |t| try tabs.append(self.allocator(), try self.tab_of(t));
        };
        if (tabs.items.len == 0) try tabs.append(self.allocator(), try self.tab_of(v));
        const active: usize = @intCast(@max(0, get_int(v, "active") orelse 0));
        return self.new_pane(tabs.items, active);
    }

    fn tab_of(self: *Scene, v: std.json.Value) !Tab {
        if (v != .object) return .{};
        return .{
            .title = try self.allocator().dupe(u8, get_str(v, "title") orelse ""),
            .app = try self.dupe_opt(get_str(v, "app")),
            .content = try self.strings_of(v.object.get("content")),
        };
    }

    fn strings_of(self: *Scene, v: ?std.json.Value) ![]const []const u8 {
        const value = v orelse return &.{};
        if (value != .array) return &.{};
        var out: std.ArrayListUnmanaged([]const u8) = .empty;
        for (value.array.items) |item| {
            if (item == .string) try out.append(self.allocator(), try self.allocator().dupe(u8, item.string));
        }
        return out.items;
    }

    fn dupe_opt(self: *Scene, s: ?[]const u8) !?[]const u8 {
        return if (s) |v| try self.allocator().dupe(u8, v) else null;
    }

    /// The JSON of the scene, with an indentation of 2: a window of one pane
    /// with one tab is a plain window, a window of one pane with tabs has
    /// `tabs` and `active`, and a window with splits has `tree` and `pane`.
    pub fn stringify(self: *const Scene, gpa: Allocator) ![]u8 {
        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var s: std.json.Stringify = .{ .writer = &out.writer, .options = .{ .whitespace = .indent_2 } };
        self.write(&s) catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    fn write(self: *const Scene, s: *std.json.Stringify) !void {
        try s.beginObject();
        try s.objectField("windows");
        try s.beginArray();
        for (self.windows.items) |win| try write_window(s, win);
        try s.endArray();
        try s.objectField("notifications");
        try s.beginArray();
        for (self.notifications.items) |n| try write_notification(s, n);
        try s.endArray();
        try s.endObject();
    }

    fn write_window(s: *std.json.Stringify, win: *const Window) !void {
        try s.beginObject();
        const single: ?Tab = switch (win.tree.*) {
            .pane => |p| if (p.tabs.items.len == 1) p.tabs.items[0] else null,
            .split => null,
        };
        if (single) |t| {
            try s.objectField("title");
            try s.write(t.title);
            if (t.app) |app| {
                try s.objectField("app");
                try s.write(app);
            }
        }
        try s.objectField("x");
        try s.write(win.x);
        try s.objectField("y");
        try s.write(win.y);
        try s.objectField("w");
        try s.write(win.w);
        try s.objectField("h");
        try s.write(win.h);
        if (win.focused) {
            try s.objectField("focused");
            try s.write(true);
        }
        if (win.floating) {
            try s.objectField("floating");
            try s.write(true);
        }
        if (win.maximized) {
            try s.objectField("maximized");
            try s.write(true);
        }
        if (win.decorations == .csd) {
            try s.objectField("decorations");
            try s.write("csd");
        }
        switch (win.sandbox) {
            .none => {},
            .controls => {
                try s.objectField("sandbox");
                try s.write(true);
            },
            .named => |n| {
                try s.objectField("sandbox");
                if (n.color == null and !n.warning and n.info == null) {
                    try s.write(n.name);
                } else {
                    try s.beginObject();
                    try s.objectField("name");
                    try s.write(n.name);
                    if (n.color) |c| {
                        try s.objectField("color");
                        try write_color(s, c);
                    }
                    if (n.warning) {
                        try s.objectField("warning");
                        try s.write(true);
                    }
                    if (n.info) |info| {
                        try s.objectField("info");
                        try s.write(info);
                    }
                    try s.endObject();
                }
            },
        }
        if (single) |t| {
            try s.objectField("content");
            try s.write(t.content);
        } else switch (win.tree.*) {
            .pane => |p| {
                try s.objectField("active");
                try s.write(p.active);
                try s.objectField("tabs");
                try write_tabs(s, p);
            },
            .split => {
                try s.objectField("pane");
                try s.write(win.pane);
                try s.objectField("tree");
                try write_node(s, win.tree);
            },
        }
        try s.endObject();
    }

    fn write_tabs(s: *std.json.Stringify, p: Pane) !void {
        try s.beginArray();
        for (p.tabs.items) |t| {
            try s.beginObject();
            try s.objectField("title");
            try s.write(t.title);
            if (t.app) |app| {
                try s.objectField("app");
                try s.write(app);
            }
            try s.objectField("content");
            try s.write(t.content);
            try s.endObject();
        }
        try s.endArray();
    }

    fn write_node(s: *std.json.Stringify, node: *const Node) !void {
        try s.beginObject();
        switch (node.*) {
            .pane => |p| {
                try s.objectField("active");
                try s.write(p.active);
                try s.objectField("tabs");
                try write_tabs(s, p);
            },
            .split => |sp| {
                try s.objectField("layout");
                try s.write(@tagName(sp.layout));
                try s.objectField("ratio");
                try s.write(sp.ratio);
                try s.objectField("left");
                try write_node(s, sp.left);
                try s.objectField("right");
                try write_node(s, sp.right);
            },
        }
        try s.endObject();
    }

    fn write_notification(s: *std.json.Stringify, n: Notification) !void {
        try s.beginObject();
        if (n.more) |more| {
            try s.objectField("more");
            try s.write(more);
            try s.endObject();
            return;
        }
        if (n.app) |v| {
            try s.objectField("app");
            try s.write(v);
        }
        if (n.summary) |v| {
            try s.objectField("summary");
            try s.write(v);
        }
        if (n.body) |v| {
            try s.objectField("body");
            try s.write(v);
        }
        if (n.urgency != .normal) {
            try s.objectField("urgency");
            try s.write(@tagName(n.urgency));
        }
        if (n.icon) {
            try s.objectField("icon");
            try s.write(true);
        }
        if (n.progress) |v| {
            try s.objectField("progress");
            try s.write(v);
        }
        if (n.actions.len > 0) {
            try s.objectField("actions");
            try s.write(n.actions);
        }
        if (n.sandbox) {
            try s.objectField("sandbox");
            try s.write(true);
        }
        try s.objectField("timeout");
        try s.write(n.timeout);
        if (n.elapsed != 0) {
            try s.objectField("elapsed");
            try s.write(n.elapsed);
        }
        if (n.seen) {
            try s.objectField("seen");
            try s.write(true);
        }
        if (n.default_action) {
            try s.objectField("defaultAction");
            try s.write(true);
        }
        if (n.bg) |c| {
            try s.objectField("bg");
            try write_color(s, c);
        }
        if (n.fg) |c| {
            try s.objectField("fg");
            try write_color(s, c);
        }
        if (n.highlight) |c| {
            try s.objectField("highlight");
            try write_color(s, c);
        }
        try s.endObject();
    }

    fn write_color(s: *std.json.Stringify, c: u32) !void {
        var buf: [8]u8 = undefined;
        try s.write(std.fmt.bufPrint(&buf, "#{x:0>6}", .{c >> 8}) catch unreachable);
    }
};


fn get_int(v: std.json.Value, key: []const u8) ?i32 {
    const f = v.object.get(key) orelse return null;
    return switch (f) {
        .integer => |i| @intCast(std.math.clamp(i, std.math.minInt(i32), std.math.maxInt(i32))),
        .float => |x| @intFromFloat(std.math.clamp(x, -1e9, 1e9)),
        else => null,
    };
}

fn get_float(v: std.json.Value, key: []const u8) ?f64 {
    const f = v.object.get(key) orelse return null;
    return switch (f) {
        .integer => |i| @floatFromInt(i),
        .float => |x| x,
        else => null,
    };
}

fn get_bool(v: std.json.Value, key: []const u8) bool {
    const f = v.object.get(key) orelse return false;
    return switch (f) {
        .bool => |b| b,
        .integer => |i| i != 0,
        else => false,
    };
}

fn get_str(v: std.json.Value, key: []const u8) ?[]const u8 {
    const f = v.object.get(key) orelse return null;
    return if (f == .string) f.string else null;
}

fn get_color(v: std.json.Value, key: []const u8) ?u32 {
    return themerc.parse_hex(get_str(v, key) orelse return null);
}


// The tests.

test "parse: a window with tabs, a plain window, a tree, and the notifications" {
    const text =
        \\{"windows": [
        \\  {"x": 24, "y": 64, "w": 560, "h": 330, "focused": true, "sandbox": true, "active": 2,
        \\   "tabs": [{"title": "a", "app": "ghostty", "content": ["l1"]}, {"title": "b"}, {"title": "c"}]},
        \\  {"title": "plain", "app": "gtk", "x": 1, "y": 2, "w": 3, "h": 4, "decorations": "csd", "sandbox": {"name": "web", "color": "#7a3e9d"}},
        \\  {"x": 0, "y": 0, "w": 10, "h": 10, "pane": 1, "floating": true,
        \\   "tree": {"layout": "vertical", "ratio": 0.3, "left": {"tabs": [{"title": "l"}]}, "right": {"title": "r"}}}
        \\], "notifications": [
        \\  {"app": "Firefox", "summary": "Done", "body": "x", "actions": ["Open"], "icon": true, "timeout": 30000, "elapsed": 9000, "urgency": "critical", "bg": "#112233"},
        \\  {"more": 3}
        \\]}
    ;
    var err: []const u8 = "";
    var err_buf: [128]u8 = undefined;
    var scene = try Scene.parse(testing.allocator, text, &err, &err_buf);
    defer scene.deinit();
    try testing.expectEqual(@as(usize, 3), scene.windows.items.len);
    const w0 = scene.windows.items[0];
    try testing.expect(w0.focused);
    try testing.expectEqual(Sandbox.controls, w0.sandbox);
    try testing.expectEqual(@as(usize, 3), w0.tree.pane.tabs.items.len);
    try testing.expectEqual(@as(usize, 2), w0.tree.pane.active);
    try testing.expectEqualStrings("c", Scene.active_tab(w0).title);
    try testing.expectEqualStrings("l1", w0.tree.pane.tabs.items[0].content[0]);
    const w1 = scene.windows.items[1];
    try testing.expectEqual(Decorations.csd, w1.decorations);
    try testing.expectEqualStrings("web", w1.sandbox.named.name);
    try testing.expectEqual(@as(?u32, 0x7a3e9dff), w1.sandbox.named.color);
    try testing.expectEqualStrings("plain", Scene.active_tab(w1).title);
    try testing.expectEqualStrings("gtk", Scene.active_tab(w1).app.?);
    const w2 = scene.windows.items[2];
    try testing.expect(w2.floating);
    try testing.expectEqual(Layout.vertical, w2.tree.split.layout);
    try testing.expectEqual(@as(usize, 2), Scene.pane_count(w2.tree));
    try testing.expectEqual(@as(usize, 1), w2.pane);
    try testing.expectEqualStrings("r", Scene.active_tab(w2).title);
    // The ids are unique.
    try testing.expect(w0.id != w1.id and w1.id != w2.id and w2.tree.split.left.id() != w2.tree.split.right.id());
    try testing.expectEqual(@as(usize, 2), scene.notifications.items.len);
    const n = scene.notifications.items[0];
    try testing.expectEqual(Urgency.critical, n.urgency);
    try testing.expectEqual(@as(i64, 30000), n.timeout);
    try testing.expectEqual(@as(?u32, 0x112233ff), n.bg);
    try testing.expectEqualStrings("Open", n.actions[0]);
    try testing.expectEqual(@as(?i32, 3), scene.notifications.items[1].more);
}

test "parse: a bad text gives the error, a pane index out of range is clamped" {
    var err: []const u8 = "";
    var err_buf: [128]u8 = undefined;
    try testing.expectError(error.InvalidScene, Scene.parse(testing.allocator, "{", &err, &err_buf));
    try testing.expect(err.len > 0);
    try testing.expectError(error.InvalidScene, Scene.parse(testing.allocator, "[]", &err, &err_buf));
    var scene = try Scene.parse(testing.allocator, "{\"windows\": [{\"pane\": 7, \"active\": 9, \"tabs\": [{\"title\": \"a\"}]}]}", &err, &err_buf);
    defer scene.deinit();
    try testing.expectEqual(@as(usize, 0), scene.windows.items[0].pane);
    try testing.expectEqual(@as(usize, 0), scene.windows.items[0].tree.pane.active);
}

test "stringify: a plain window, a window with tabs and a window with a tree go back the same" {
    const text =
        \\{"windows": [
        \\  {"title": "plain", "app": "gtk", "x": 1, "y": 2, "w": 3, "h": 4, "focused": true, "sandbox": "web", "content": ["a", "b"]},
        \\  {"x": 5, "y": 6, "w": 7, "h": 8, "sandbox": true, "active": 1, "tabs": [{"title": "a", "content": []}, {"title": "b", "app": "x", "content": ["c"]}]},
        \\  {"x": 0, "y": 0, "w": 10, "h": 10, "maximized": true, "pane": 1, "tree": {"layout": "horizontal", "ratio": 0.5, "left": {"active": 0, "tabs": [{"title": "l", "content": []}]}, "right": {"active": 0, "tabs": [{"title": "r", "content": []}]}}}
        \\], "notifications": [{"app": "A", "summary": "S", "body": "B", "timeout": 0}, {"more": 2}]}
    ;
    var err: []const u8 = "";
    var err_buf: [128]u8 = undefined;
    var scene = try Scene.parse(testing.allocator, text, &err, &err_buf);
    defer scene.deinit();
    const json = try scene.stringify(testing.allocator);
    defer testing.allocator.free(json);
    var again = try Scene.parse(testing.allocator, json, &err, &err_buf);
    defer again.deinit();
    const json2 = try again.stringify(testing.allocator);
    defer testing.allocator.free(json2);
    try testing.expectEqualStrings(json, json2);
    try testing.expect(mem.indexOf(u8, json, "\"title\": \"plain\"") != null);
    try testing.expect(mem.indexOf(u8, json, "\"sandbox\": \"web\"") != null);
    try testing.expect(mem.indexOf(u8, json, "\"active\": 1") != null);
    try testing.expect(mem.indexOf(u8, json, "\"layout\": \"horizontal\"") != null);
    try testing.expect(mem.indexOf(u8, json, "\"more\": 2") != null);
}

test "focus_window puts the window last; set_focused_pane follows a pane" {
    var scene: Scene = .init(testing.allocator);
    defer scene.deinit();
    const a = try scene.add_window(.{ .id = scene.new_id(), .tree = try scene.new_pane(&.{.{ .title = "a" }}, 0), .focused = true });
    const b = try scene.add_window(.{ .id = scene.new_id(), .tree = try scene.new_pane(&.{.{ .title = "b" }}, 0) });
    scene.focus_window(a);
    try testing.expect(a.focused and !b.focused);
    try testing.expectEqual(a, scene.windows.items[1]);
    scene.remove_window(a);
    try testing.expect(b.focused);
    try testing.expectEqual(@as(usize, 1), scene.windows.items.len);
    try testing.expectEqual(b.tree, Scene.find_node(b.tree, b.tree.id()).?);
    Scene.set_focused_pane(b, &b.tree.pane);
    try testing.expectEqual(@as(usize, 0), b.pane);
}
