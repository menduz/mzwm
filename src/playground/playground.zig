//! The playground: the themes, the fonts, the controls, the scene, the
//! pointer and the frame together. src/wasm/root.zig gives its
//! functions to the page; the tests run it with the test font.

const Self = @This();

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

const scene_zig = @import("scene.zig");
const state_zig = @import("state.zig");
const themes_zig = @import("themes.zig");
const font_zig = @import("font.zig");
const canvas_zig = @import("canvas.zig");
const draw = @import("draw.zig");
const tabs_zig = @import("lib").tabs;
const sandbox_zig = @import("lib").sandbox;
const pointer = @import("pointer.zig");
const presets = @import("presets.zig");
const decoration = @import("lib").decoration;
const tab_bar = @import("lib").tabs.tab_bar;
const palette = @import("lib").theme.palette;
const hint_labels = @import("lib").hints.labels;

pub const Scene = scene_zig.Scene;
pub const Config = state_zig.Config;


gpa: Allocator,
themes: themes_zig.Themes,
fonts: font_zig.Fonts,
/// The values of the page, in `parsed`; `cfg` has the themes of the
/// defaults.
parsed: ?std.json.Parsed(Config) = null,
cfg: Config = .{},
scene: Scene,
/// The error of the last `set_scene`, or null. Owned.
scene_error: ?[]u8 = null,
/// The memory of the frame: the canvas, the regions and the labels of the
/// last `render`. `reset` at each render.
frame: std.heap.ArenaAllocator,
/// The last frame, for the pointer and the inspector.
last: ?draw.Ctx = null,
ps: pointer.State,
started: bool = false,
/// The keyboard hints show (KH2), with the typed keys; null: they do not.
hints: ?Hints = null,
/// The elements with a hint in the last frame, with their labels.
hint_items: []const draw.HintItem = &.{},

pub const Hints = struct {
    typed: [hint_labels.max_len]u8 = undefined,
    len: usize = 0,

    pub fn slice(self: *const Hints) []const u8 {
        return self.typed[0..self.len];
    }
};


pub fn init(gpa: Allocator, source: font_zig.Source) Self {
    return .{
        .gpa = gpa,
        .themes = .init(gpa),
        .fonts = .init(gpa, source),
        .scene = .init(gpa),
        .frame = .init(gpa),
        .ps = .init(gpa),
    };
}

pub fn deinit(self: *Self) void {
    self.themes.deinit();
    self.fonts.deinit();
    if (self.parsed) |p| p.deinit();
    self.scene.deinit();
    if (self.scene_error) |e| self.gpa.free(e);
    self.frame.deinit();
    self.ps.deinit();
}

/// A theme of the page: the text of its xfwm4/themerc. Before `start`, or
/// at a change of the theme editor.
pub fn set_theme(self: *Self, name: []const u8, text: []const u8) !void {
    try self.themes.set(name, text);
}

/// The page gave its themes: the builtin themes when it gave none, the
/// defaults of the controls, and the default scene.
pub fn start(self: *Self) !void {
    try self.themes.add_builtin();
    self.cfg = Config.with_themes(.{}, &self.themes);
    if (self.scene.windows.items.len == 0) try self.set_scene(presets.default_scene);
    self.started = true;
}

/// The description of the controls, for the form of the page. The caller
/// frees it.
pub fn controls_json(self: *Self, gpa: Allocator) ![]u8 {
    return state_zig.controls_json(gpa, &self.themes);
}

/// The values of the controls, as JSON.
pub fn set_state(self: *Self, json: []const u8) !void {
    const parsed = try Config.parse(self.gpa, json);
    if (self.parsed) |p| p.deinit();
    self.parsed = parsed;
    self.cfg = parsed.value.with_themes(&self.themes);
}

/// The scene, as JSON. A bad text keeps the scene, and `scene_error` tells
/// what is wrong.
pub fn set_scene(self: *Self, json: []const u8) !void {
    var err: []const u8 = "";
    var err_buf: [256]u8 = undefined;
    var scene = Scene.parse(self.gpa, json, &err, &err_buf) catch |e| switch (e) {
        error.InvalidScene => {
            try self.set_error(err);
            return;
        },
        error.OutOfMemory => return e,
    };
    errdefer scene.deinit();
    try self.set_error(null);
    self.scene.deinit();
    self.scene = scene;
    // The pointer refers to the scene of before.
    self.ps.drag = null;
    self.ps.held = null;
    self.ps.hover = null;
}

fn set_error(self: *Self, text: ?[]const u8) !void {
    if (self.scene_error) |e| self.gpa.free(e);
    self.scene_error = if (text) |t| try self.gpa.dupe(u8, t) else null;
}

/// The JSON of the scene, for the text box of the page. The caller frees
/// it.
pub fn scene_json(self: *Self, gpa: Allocator) ![]u8 {
    return self.scene.stringify(gpa);
}

/// The scene of a preset. null: no such preset.
pub fn preset(name: []const u8) ?[]const u8 {
    return presets.get(name);
}

fn font_for(self: *Self, bold: bool) !*font_zig.Font {
    return self.fonts.get(font_zig.px_of(self.cfg.font_size, self.cfg.scale), bold, self.cfg.font);
}

/// Draw the screen at the time `clock` (milliseconds, for the animation).
/// Returns the canvas of the frame, valid until the next render.
pub fn render(self: *Self, clock: i64) !*canvas_zig.Canvas {
    _ = self.frame.reset(.retain_capacity);
    const frame = self.frame.allocator();
    const cfg = &self.cfg;
    const font = try self.font_for(false);
    const bold = try self.font_for(true);
    const scale = @max(1, cfg.scale);
    const canvas = try frame.create(canvas_zig.Canvas);
    canvas.* = try canvas_zig.Canvas.init(frame, @divFloor(cfg.output_width * @as(i32, @intCast(scale)), 120), @divFloor(cfg.output_height * @as(i32, @intCast(scale)), 120), font);
    self.last = .{
        .frame = frame,
        .cfg = cfg,
        .sc = &self.scene,
        .c = canvas,
        .font = font,
        .bold = bold,
        .host = self.themes.get(cfg.host_theme_name()),
        .sb = self.themes.get(cfg.sandbox_theme_name()),
        .scale = scale,
        .blink_on = if (cfg.animate) @mod(@divFloor(clock, 150), 2) == 0 else cfg.blink_on,
        .clock = clock,
        .bar_h = draw.bar_height(cfg, scale, font.height()),
        .ps = &self.ps,
    };
    try draw.render(&self.last.?);
    self.hint_items = &.{};
    if (self.hints) |*h| self.hint_items = try draw.draw_hints(&self.last.?, h.slice());
    return canvas;
}

// The pointer, in physical pixels of the screen. Each function gives the
// flags of pointer.Result.

pub fn pointer_down(self: *Self, x: i32, y: i32, button: u32) u32 {
    const ctx = &(self.last orelse return 0);
    return pointer.down(ctx, &self.ps, x, y, button).flags();
}

pub fn pointer_move(self: *Self, x: i32, y: i32) u32 {
    const ctx = &(self.last orelse return 0);
    return pointer.move(ctx, &self.ps, x, y).flags();
}

pub fn pointer_up(self: *Self) u32 {
    const ctx = &(self.last orelse return 0);
    return pointer.up(ctx, &self.ps).flags();
}

pub fn pointer_leave(self: *Self) u32 {
    return pointer.leave(&self.ps).flags();
}

pub fn pointer_dblclick(self: *Self, x: i32, y: i32) u32 {
    const ctx = &(self.last orelse return 0);
    return pointer.dblclick(ctx, &self.ps, x, y).flags();
}

pub fn cursor(self: *Self) pointer.Cursor {
    const ctx = &(self.last orelse return .default);
    return pointer.cursor(ctx, &self.ps);
}

/// The tap of Ctrl and Super: the hints show, or go (KH1). The flags of
/// pointer.Result: 1, draw again.
pub fn hints_toggle(self: *Self) u32 {
    self.hints = if (self.hints == null) .{} else null;
    return 1;
}

/// A key while the hints show (KH2, KH7): a character of a label, 8
/// (BackSpace) or 27 (Escape). The typed keys that are a label act on its
/// element as a left click at its center (KH8). The flags of
/// pointer.Result.
pub fn hints_key(self: *Self, key: u32) u32 {
    const h = &(self.hints orelse return 0);
    switch (key) {
        27 => self.hints = null,
        8 => if (h.len == 0) {
            self.hints = null;
        } else {
            h.len -= 1;
        },
        else => {
            if (key > 127 or h.len == h.typed.len) return 0;
            h.typed[h.len] = @intCast(key);
            const typed = h.typed[0 .. h.len + 1];
            const alphabet: hint_labels.Alphabet = .{};
            var target: ?hint_labels.Element = null;
            var continues = false;
            for (self.hint_items) |it| switch (hint_labels.match(alphabet, &it.label, typed)) {
                .exact => target = it.element,
                .prefix => continues = true,
                .no => {},
            };
            // A key that continues no label does nothing.
            if (target == null and !continues) return 0;
            h.len += 1;
            if (target) |e| {
                self.hints = null;
                const x = e.rect.x + @divFloor(e.rect.w, 2);
                const y = e.rect.y + @divFloor(e.rect.h, 2);
                const ctx = &(self.last orelse return 1);
                return 1 | pointer.down(ctx, &self.ps, x, y, 0).flags() | pointer.up(ctx, &self.ps).flags();
            }
        },
    }
    return 1;
}

/// The states of the URL: `hints=on` (the hints show, KH2) or `hints=VA`
/// (the hints show with the typed keys VA, KH7), `focus=1` (the window 1 of the scene has the
/// focus, for example the floating window above a maximized one, BR12),
/// and the states of the pointer, `hover=...`, `drag=...` and `move=...`
/// (refer to pointer.zig). Returns true when the state exists.
pub fn demo(self: *Self, key: []const u8, spec: []const u8) bool {
    if (mem.eql(u8, key, "focus")) return self.demo_focus(spec);
    if (mem.eql(u8, key, "hints")) {
        var h: Hints = .{};
        if (!mem.eql(u8, spec, "on")) {
            h.len = @min(spec.len, h.typed.len);
            @memcpy(h.typed[0..h.len], spec[0..h.len]);
        }
        self.hints = h;
        return true;
    }
    const ctx = &(self.last orelse return false);
    if (mem.eql(u8, key, "hover")) return pointer.demo_hover(ctx, &self.ps, spec);
    if (mem.eql(u8, key, "drag")) return pointer.demo_drag(ctx, &self.ps, spec);
    if (mem.eql(u8, key, "move")) return pointer.demo_move(ctx, &self.ps, spec);
    return false;
}

/// `#focus=1`: the window 1 of the scene (in its order before the focus)
/// gets the focus and the top of the stack, as a click on it. Returns true
/// when the window exists.
fn demo_focus(self: *Self, spec: []const u8) bool {
    const i = std.fmt.parseInt(usize, spec, 10) catch return false;
    if (i >= self.scene.windows.items.len) return false;
    self.scene.focus_window(self.scene.windows.items[i]);
    return true;
}

/// The inspector: the pixel at (`x`, `y`) of the screen, as JSON: the
/// place, the color, the parts of kwm there (from the top), and the drop of
/// a dragged tab. The caller frees it.
pub fn inspect(self: *Self, gpa: Allocator, x: i32, y: i32) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var s: std.json.Stringify = .{ .writer = &out.writer, .options = .{} };
    self.write_inspect(&s, x, y) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn write_inspect(self: *Self, s: *std.json.Stringify, x: i32, y: i32) !void {
    try s.beginObject();
    const ctx = &(self.last orelse {
        try s.endObject();
        return;
    });
    const c = ctx.c;
    if (x < 0 or y < 0 or x >= c.width or y >= c.height) {
        try s.endObject();
        return;
    }
    try s.objectField("x");
    try s.write(x);
    try s.objectField("y");
    try s.write(y);
    try s.objectField("lx");
    try s.write(ctx.p2l(x));
    try s.objectField("ly");
    try s.write(ctx.p2l(y));
    var buf: [8]u8 = undefined;
    try s.objectField("hex");
    try s.write(std.fmt.bufPrint(&buf, "#{x:0>6}", .{c.color_at(x, y) >> 8}) catch unreachable);
    var parts: std.ArrayListUnmanaged(*const canvas_zig.Region) = .empty;
    defer parts.deinit(self.gpa);
    try c.regions_at(x, y, &parts, self.gpa);
    try s.objectField("parts");
    try s.beginArray();
    for (parts.items, 0..) |r, i| {
        if (i >= 4) break;
        try s.write(r.label);
    }
    try s.endArray();
    if (parts.items.len > 0) {
        const top = parts.items[0];
        try s.objectField("in");
        try s.beginArray();
        try s.write(x - top.rect.x);
        try s.write(y - top.rect.y);
        try s.endArray();
    }
    if (self.ps.drag) |d| if (d.started and d.kind == .tab) {
        try s.objectField("drop");
        try s.write(describe_target(ctx, d));
    };
    try s.endObject();
}

fn describe_target(ctx: *draw.Ctx, d: pointer.Drag) []const u8 {
    const t = d.target orelse return "?";
    const name = struct {
        fn of(c: *draw.Ctx, id: u32) []const u8 {
            const win = c.sc.window_by_id(id) orelse return "?";
            return draw.cgroup_of(c.cfg, win);
        }
    }.of;
    return switch (t) {
        .insert => |i| ctx.frame.dupe(u8, std.fmt.allocPrint(ctx.frame, "tab {d} of a pane of a host window of {s}", .{ i.index, name(ctx, i.win) }) catch "?") catch "?",
        .split => |sp| std.fmt.allocPrint(ctx.frame, "a split: the tab at the {s} of the pane", .{draw.side_name(sp.direction)}) catch "?",
        .stay => "the tab stays: it is alone in its pane",
        .refused => |r| std.fmt.allocPrint(ctx.frame, "refused, {s} is not {s}", .{ name(ctx, r.win), name(ctx, d.src.win) }) catch "?",
        .detach => "a new host window",
    };
}


// The tests: the whole playground with the test font.

/// The font of the tests lives as long as the tests: the fonts keep a
/// pointer to it.
var test_source: font_zig.TestSource = .{};

fn test_playground() !Self {
    var pg: Self = .init(testing.allocator, test_source.source());
    try pg.start();
    return pg;
}

test "render: the default scene draws the desktop, the windows, the bar and the notifications" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_state("{\"output_width\": 1280, \"output_height\": 720}");
    const c = try pg.render(0);
    try testing.expectEqual(@as(i32, 1280), c.width);
    try testing.expectEqual(@as(i32, 720), c.height);
    // The desktop color of the light theme.
    try testing.expectEqual(@as(u32, 0x3a6ea5ff), c.color_at(1279, 719));
    // The bar at the top: the bar color of the light theme.
    try testing.expectEqual(@as(u32, 0xffffffff), c.color_at(1279, 0));
    // A window: the client at (24, 64) has the window color.
    try testing.expectEqual(@as(u32, 0xd4d0c8ff), c.color_at(30, 70));
    // The title bar of the first window, a tab bar of 23 px above its
    // client, has the caption gradient of the focused window of the theme
    // of the sandbox (win-classic-light here): active_color_1 at its left
    // end, not the desktop through the row.
    const light = pg.themes.get("win-classic-light");
    try testing.expectEqual(light.get("active_color_1").?, c.color_at(24, 41));
    // The regions name the parts: the title bar of the first window above
    // its client, with a tab bar (three tabs).
    var parts: std.ArrayListUnmanaged(*const canvas_zig.Region) = .empty;
    defer parts.deinit(testing.allocator);
    try c.regions_at(100, 64 - 10, &parts, testing.allocator);
    try testing.expect(parts.items.len > 0);
    // From the top: a tab, ..., the title bar of the window 0, the desktop.
    try testing.expectEqualStrings("desktop", parts.items[parts.items.len - 1].label);
    var has_tab = false;
    var has_window = false;
    for (parts.items) |r| {
        if (mem.indexOf(u8, r.label, "tab ") != null) has_tab = true;
        if (mem.indexOf(u8, r.label, "window 0") != null) has_window = true;
    }
    try testing.expect(has_tab and has_window);
    // A host window with one tab has a tab bar of 23 px too (HW7).
    const w2 = pg.scene.windows.items[2];
    try testing.expectEqual(@as(i32, 23), draw.title_height(&pg.cfg, w2));
    try testing.expectEqual(@as(i32, 23), draw.title_height(&pg.cfg, pg.scene.windows.items[0]));
    // The inspector.
    const json = try pg.inspect(testing.allocator, 30, 70);
    defer testing.allocator.free(json);
    try testing.expect(mem.indexOf(u8, json, "\"hex\":\"#d4d0c8\"") != null);
    try testing.expect(mem.indexOf(u8, json, "client") != null);
}

/// The rectangle of the first region of `c` with a hit of `kind` for the
/// window `win`, and for the tab `tab` when given. null: none.
fn hit_rect(c: *const canvas_zig.Canvas, kind: canvas_zig.Hit.Kind, win: u32, tab: ?usize) ?canvas_zig.Rect {
    for (c.regions.items) |r| {
        const h = r.hit orelse continue;
        if (h.kind != kind or h.win != win) continue;
        if (tab) |t| {
            if (h.tab == null or h.tab.? != t) continue;
        }
        return r.rect;
    }
    return null;
}

test "tabs: an inactive tab has a dim face over the caption behind it, lighter under the pointer; the active tab the plain face (HW7)" {
    var pg = try test_playground();
    defer pg.deinit();
    var c = try pg.render(0);
    // The window 0 of the default scene: a host window of the sandbox code
    // (win-classic-light) with three tabs, the tab 2 active.
    const win0 = pg.scene.windows.items[0];
    try testing.expectEqual(@as(usize, 2), win0.tree.pane.tabs.active);
    const caption = hit_rect(c, .titlebar, win0.id, null).?;
    const tab0 = hit_rect(c, .tab, win0.id, 0).?;
    const tab2 = hit_rect(c, .tab, win0.id, 2).?;
    const light = pg.themes.get("win-classic-light");
    const face = light.get("active_color_2").?;
    // The caption of the focused window is the gradient from
    // active_color_1 to active_gradient_color over the title bar; the face
    // of the inactive tab is dim over its color at the center of the tab.
    const behind = decoration.gradient(light.get("active_color_1").?, light.get("active_gradient_color").?, tab0.x + @divFloor(tab0.w, 2) - caption.x, caption.w);
    const dim = tab_bar.dimmed(face, behind, tab_bar.dim_opacity_percent, tab_bar.dim_desaturate_percent);
    try testing.expect(dim != face);
    // Inside the top and the left edge of each tab: the dim face of the
    // inactive tab, the plain face of the active tab.
    try testing.expectEqual(dim, c.color_at(tab0.x + 2, tab0.y + 1));
    try testing.expectEqual(face, c.color_at(tab2.x + 2, tab2.y + 1));
    // The pointer on the inactive tab lightens its dim face.
    try testing.expect(pg.demo("hover", "tab:0:0"));
    c = try pg.render(0);
    try testing.expectEqual(tab_bar.lighter(dim, tab_bar.hover_percent), c.color_at(tab0.x + 2, tab0.y + 1));
    try testing.expectEqual(face, c.color_at(tab2.x + 2, tab2.y + 1));
}

/// A region of `c` at (`x`, `y`) has `text` in its label.
fn has_region_at(c: *const canvas_zig.Canvas, x: i32, y: i32, text: []const u8) !bool {
    var parts: std.ArrayListUnmanaged(*const canvas_zig.Region) = .empty;
    defer parts.deinit(testing.allocator);
    try c.regions_at(x, y, &parts, testing.allocator);
    for (parts.items) |r| {
        if (mem.indexOf(u8, r.label, text) != null) return true;
    }
    return false;
}

/// The first region of `c` whose label ends with `suffix`.
fn region_ending(c: *const canvas_zig.Canvas, suffix: []const u8) ?*const canvas_zig.Region {
    for (c.regions.items) |*r| {
        if (mem.endsWith(u8, r.label, suffix)) return r;
    }
    return null;
}

test "panes: the row of a pane below the top row is at its top, or at its bottom upside down (HW16)" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene(preset("splits").?);
    // The pane 2 of the splits preset is the lower right one.
    const win0 = pg.scene.windows.items[0];
    const pane2 = win0.tree.split.right.split.right.pane;

    // The default: the row above the client of the pane, 23 px; the active
    // tab starts at the third row of the row (tab_top - selected_rise).
    try pg.set_state("{\"split_tabs\": \"top\"}");
    var c = try pg.render(0);
    var row = region_ending(c, "pane 2 › row").?;
    var client = region_ending(c, "pane 2 › client").?;
    try testing.expectEqual(@as(i32, 23), row.rect.h);
    try testing.expectEqual(client.rect.y, row.rect.y + row.rect.h);
    var tab: ?canvas_zig.Rect = null;
    for (c.regions.items) |r| {
        const h = r.hit orelse continue;
        if (h.kind == .tab and h.pane == pane2.id) tab = r.rect;
    }
    try testing.expectEqual(row.rect.y + 3, tab.?.y);
    // The page edge below the tabs.
    try testing.expect(try has_region_at(c, row.rect.x + 2, row.rect.y + 22, "top edge of the page"));

    // At the bottom: the row below the client, as tall; the page edge (the
    // shadow) in its first row, and the active tab down to its last row.
    try pg.set_state("{\"split_tabs\": \"bottom\"}");
    c = try pg.render(0);
    row = region_ending(c, "pane 2 › row").?;
    client = region_ending(c, "pane 2 › client").?;
    try testing.expectEqual(@as(i32, 23), row.rect.h);
    try testing.expectEqual(row.rect.y, client.rect.y + client.rect.h);
    tab = null;
    for (c.regions.items) |r| {
        const h = r.hit orelse continue;
        if (h.kind == .tab and h.pane == pane2.id) tab = r.rect;
    }
    try testing.expectEqual(row.rect.y, tab.?.y);
    // The three rows of the caption above the active tab are below it now.
    try testing.expectEqual(row.rect.y + row.rect.h - 3, tab.?.y + tab.?.h);
    try testing.expect(try has_region_at(c, row.rect.x + 2, row.rect.y, "bottom edge of the page"));
    try testing.expect(!try has_region_at(c, row.rect.x + 2, row.rect.y, "top edge of the page"));
    // The caption is below the edge, down to the last row of the row, in
    // the inactive colors (the pane has no focus): the gradient starts at
    // the left end of the row.
    const light = pg.themes.get("win-classic-light");
    try testing.expectEqual(light.get("inactive_color_1").?, c.color_at(row.rect.x, row.rect.y + row.rect.h - 1));
    // The pane 1 is in the top row: its row stays in the title bar.
    try testing.expect(region_ending(c, "pane 1 › row") == null);
}

test "stacking: a floating window is above a maximized window, also when the maximized one has the focus (WS15)" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene(
        \\{"windows": [
        \\  {"title": "big", "app": "ghostty", "x": 0, "y": 23, "w": 1280, "h": 697, "maximized": true, "content": []},
        \\  {"title": "dialog", "app": "keepassxc", "x": 400, "y": 300, "w": 300, "h": 200, "floating": true, "focused": true, "content": []}
        \\]}
    );
    const big = pg.scene.windows.items[0];
    const dialog = pg.scene.windows.items[1];
    // The pointer in the dialog finds the dialog: it is above the maximized
    // window, which the focus of the dialog put last in the scene.
    var c = try pg.render(0);
    try testing.expectEqual(dialog.id, c.hit_at(500, 400).?.hit.?.win);
    try testing.expectEqual(big.id, c.hit_at(100, 100).?.hit.?.win);
    // The focus of the maximized window raises it among the tiled windows
    // only: the dialog stays above it.
    pg.scene.focus_window(big);
    try testing.expectEqual(big, pg.scene.windows.items[pg.scene.windows.items.len - 1]);
    c = try pg.render(0);
    try testing.expectEqual(dialog.id, c.hit_at(500, 400).?.hit.?.win);
    // The fullscreen preset shows it: the floating dialog of the host above
    // the maximized host window with the focus.
    try pg.set_scene(preset("fullscreen").?);
    c = try pg.render(0);
    const floating = pg.scene.windows.items[1];
    try testing.expect(floating.floating and !floating.focused and pg.scene.windows.items[0].maximized);
    try testing.expectEqual(floating.id, c.hit_at(600, 400).?.hit.?.win);
}

test "bar: a maximized host window with panes shows the rows of its top row in the bar (HW20)" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene(preset("splits-fullscreen").?);
    const win = pg.scene.windows.items[0];
    const left = win.tree.split.left.pane;
    const top_right = win.tree.split.right.split.left.pane;
    const bottom_right = win.tree.split.right.split.right.pane;
    try testing.expect(Scene.focused_pane(win) == bottom_right);
    var c = try pg.render(0);
    // The bar is 23 px tall (a tab bar). The tabs of the two panes of the
    // top row are in it, in the order of the panes; the tabs of the pane
    // below the top row are not.
    var left_tab: ?canvas_zig.Rect = null;
    var right_tab: ?canvas_zig.Rect = null;
    var bottom_in_bar = false;
    for (c.regions.items) |reg| {
        const h = reg.hit orelse continue;
        if (h.kind != .tab or reg.rect.y >= 23) continue;
        if (h.pane == left.id and left_tab == null) left_tab = reg.rect;
        if (h.pane == top_right.id and right_tab == null) right_tab = reg.rect;
        if (h.pane == bottom_right.id) bottom_in_bar = true;
    }
    try testing.expect(left_tab != null and right_tab != null and !bottom_in_bar);
    try testing.expect(left_tab.?.x < right_tab.?.x);
    // The panes of the top row have no row inside the window: their clients
    // start at the top of the window, below the bar; the pane below the top
    // row keeps its row.
    try testing.expect(region_ending(c, "pane 0 › row") == null);
    try testing.expect(region_ending(c, "pane 1 › row") == null);
    try testing.expect(region_ending(c, "pane 2 › row") != null);
    try testing.expectEqual(@as(i32, 23), region_ending(c, "pane 0 › client").?.rect.y);
    // The rows line up with the panes below them: the row of the left pane
    // ends where its client ends, the band between the rows is above the
    // band between the panes, and the row of the right pane starts where
    // its client starts.
    const left_client = region_ending(c, "pane 0 › client").?.rect;
    const right_client = region_ending(c, "pane 1 › client").?.rect;
    const left_row = region_ending(c, "title (the tabs of pane 0)").?.rect;
    const right_row = region_ending(c, "title (the tabs of pane 1)").?.rect;
    const band = region_ending(c, "band between the rows").?.rect;
    try testing.expectEqual(left_client.x + left_client.w, left_row.x + left_row.w);
    try testing.expectEqual(left_client.x + left_client.w, band.x);
    try testing.expectEqual(right_client.x, band.x + band.w);
    try testing.expectEqual(right_client.x, right_row.x);
    // A click on a tab of the left pane in the bar focuses that pane.
    _ = pg.pointer_down(left_tab.?.x + 4, left_tab.?.y + 4, 0);
    _ = pg.pointer_up();
    try testing.expect(Scene.focused_pane(win) == left);
    c = try pg.render(0);
    try testing.expect(region_ending(c, "pane 0 › row") == null);
}

test "bar: the bar keeps the maximized window in its title area while a floating window has the focus (BR12)" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene(preset("fullscreen").?);
    const big = pg.scene.windows.items[0];
    const dialog = pg.scene.windows.items[1];
    // The maximized host window has the focus: the bar shows its tag and
    // its tabs (HW12).
    var c = try pg.render(0);
    try testing.expectEqual(big, draw.bar_window(&pg.scene).?);
    const before = region_ending(c, "title (the tabs of the window)").?;
    try testing.expectEqual(big.id, before.hit.?.win);
    const before_rect = before.rect;
    // The dialog takes the focus (#focus=1): the window of the bar stays.
    try testing.expect(pg.demo("focus", "1"));
    try testing.expect(dialog.focused and !big.focused);
    c = try pg.render(0);
    try testing.expectEqual(big, draw.bar_window(&pg.scene).?);
    const after = region_ending(c, "title (the tabs of the window)").?;
    try testing.expectEqual(big.id, after.hit.?.win);
    try testing.expectEqual(before_rect, after.rect);
    // The tabs of the maximized window are in the bar, and the window has
    // no sandbox label: the bar shows its name (sandbox_name_in_bar).
    var tab1: ?canvas_zig.Rect = null;
    for (c.regions.items) |r| {
        const h = r.hit orelse continue;
        if (h.kind == .tab and h.win == big.id and h.tab == 1 and r.rect.y < after.rect.h) tab1 = r.rect;
    }
    try testing.expect(tab1 != null);
    try testing.expect(region_ending(c, "sandbox label") == null);
    // The pixels: the title area has the caption of the theme of the
    // sandbox (the gradient ends at its right end), not the title of the
    // dialog.
    const colors = palette.title_colors(pg.themes.get("win-classic-light"), true);
    try testing.expectEqual(colors.end, c.color_at(after.rect.x + after.rect.w - 1, 0));
    // A click on a tab in the bar selects it and focuses the maximized
    // window.
    _ = pg.pointer_down(tab1.?.x + 4, tab1.?.y + 4, 0);
    _ = pg.pointer_up();
    try testing.expect(big.focused and !dialog.focused);
    try testing.expectEqual(@as(usize, 1), big.tree.pane.tabs.active);
    // Without a maximized window, the bar shows the focused window (BR8):
    // the default scene, then with its floating window focused.
    try pg.set_scene(preset("default").?);
    try testing.expectEqual(pg.scene.windows.items[0], draw.bar_window(&pg.scene).?);
    const keepass = pg.scene.windows.items[4];
    try testing.expect(keepass.floating);
    try testing.expect(pg.demo("focus", "4"));
    c = try pg.render(0);
    try testing.expectEqual(keepass, draw.bar_window(&pg.scene).?);
    try testing.expect(region_ending(c, "title (the tabs of the window)") == null);
    try testing.expect(region_ending(c, "title") != null);
    // A window that does not exist is no state.
    try testing.expect(!pg.demo("focus", "9"));
}

test "pointer: a click selects a tab and focuses the window; a drag of a tab out of the bar detaches it" {
    var pg = try test_playground();
    defer pg.deinit();
    _ = try pg.render(0);
    const c = pg.last.?.c;
    // The region of the tab 0 of the window 0.
    var tab0: ?canvas_zig.Rect = null;
    var tab2: ?canvas_zig.Rect = null;
    const win0 = pg.scene.windows.items[0];
    for (c.regions.items) |r| {
        const h = r.hit orelse continue;
        if (h.kind == .tab and h.win == win0.id and h.tab == 0) tab0 = r.rect;
        if (h.kind == .tab and h.win == win0.id and h.tab == 2) tab2 = r.rect;
    }
    try testing.expect(tab0 != null and tab2 != null);
    // Focus another window first.
    const w1 = pg.scene.windows.items[1];
    pg.scene.focus_window(w1);
    _ = try pg.render(0);
    // A click on the tab 0 of the window 0.
    const p0: pointer.Point = .{ .x = tab0.?.x + 4, .y = tab0.?.y + 4 };
    _ = pg.pointer_down(p0.x, p0.y, 0);
    const flags = pg.pointer_up();
    try testing.expect(flags & 2 != 0);
    try testing.expect(win0.focused);
    try testing.expectEqual(@as(usize, 0), win0.tree.pane.tabs.active);
    try testing.expectEqual(win0, pg.scene.windows.items[pg.scene.windows.items.len - 1]);
    _ = try pg.render(0);
    // A drag of the tab 2 to the desktop: a new window with that tab.
    const windows_before = pg.scene.windows.items.len;
    const p2: pointer.Point = .{ .x = tab2.?.x + 4, .y = tab2.?.y + 4 };
    _ = pg.pointer_down(p2.x, p2.y, 0);
    _ = pg.pointer_move(p2.x + 20, p2.y + 20);
    // Below the windows, on the desktop.
    _ = pg.pointer_move(700, 705);
    try testing.expect(pg.ps.drag.?.started);
    try testing.expectEqual(pointer.Target.detach, pg.ps.drag.?.target.?);
    _ = pg.pointer_up();
    try testing.expectEqual(windows_before + 1, pg.scene.windows.items.len);
    try testing.expectEqual(@as(usize, 2), win0.tree.pane.tabs.len());
    const nw = pg.scene.windows.items[pg.scene.windows.items.len - 1];
    try testing.expectEqualStrings("htop", Scene.active_tab(nw).title);
    try testing.expect(nw.focused);
    // The scene goes back to JSON with the new window.
    const json = try pg.scene_json(testing.allocator);
    defer testing.allocator.free(json);
    try testing.expect(mem.indexOf(u8, json, "\"title\": \"htop\"") != null);
}

test "pointer: a drag of the border resizes a window; a corner moves two edges" {
    var pg = try test_playground();
    defer pg.deinit();
    _ = try pg.render(0);
    // The frame (the region of kind window) of the floating window 4.
    const w4 = pg.scene.windows.items[4];
    const frame = struct {
        fn of(p: *Self, id: u32) ?canvas_zig.Rect {
            var found: ?canvas_zig.Rect = null;
            for (p.last.?.c.regions.items) |r| {
                const h = r.hit orelse continue;
                if (h.kind == .window and h.win == id) found = r.rect;
            }
            return found;
        }
    }.of;
    var f = frame(&pg, w4.id).?;
    const x0 = w4.x;
    const y0 = w4.y;
    const w0 = w4.w;
    const h0 = w4.h;
    // The right edge, 40 px to the right: wider, the left edge stays.
    _ = pg.pointer_move(f.x + f.w - 1, f.y + @divFloor(f.h, 2));
    try testing.expectEqual(pointer.Cursor.ew_resize, pg.cursor());
    _ = pg.pointer_down(f.x + f.w - 1, f.y + @divFloor(f.h, 2), 0);
    _ = pg.pointer_move(f.x + f.w - 1 + 40, f.y + @divFloor(f.h, 2));
    _ = pg.pointer_up();
    try testing.expectEqual(w0 + 40, w4.w);
    try testing.expectEqual(x0, w4.x);
    try testing.expectEqual(h0, w4.h);
    // The top left corner, 10 px up and left: both edges move.
    _ = try pg.render(0);
    f = frame(&pg, w4.id).?;
    _ = pg.pointer_move(f.x + 1, f.y + 1);
    try testing.expectEqual(pointer.Cursor.nwse_resize, pg.cursor());
    _ = pg.pointer_down(f.x + 1, f.y + 1, 0);
    _ = pg.pointer_move(f.x + 1 - 10, f.y + 1 - 10);
    _ = pg.pointer_up();
    try testing.expectEqual(w0 + 50, w4.w);
    try testing.expectEqual(x0 - 10, w4.x);
    try testing.expectEqual(h0 + 10, w4.h);
    try testing.expectEqual(y0 - 10, w4.y);
    // The bottom edge far up: not below the minimum height (WS12).
    _ = try pg.render(0);
    f = frame(&pg, w4.id).?;
    _ = pg.pointer_move(f.x + @divFloor(f.w, 2), f.y + f.h - 1);
    try testing.expectEqual(pointer.Cursor.ns_resize, pg.cursor());
    _ = pg.pointer_down(f.x + @divFloor(f.w, 2), f.y + f.h - 1, 0);
    _ = pg.pointer_move(f.x + @divFloor(f.w, 2), f.y + f.h - 1 - 500);
    _ = pg.pointer_up();
    try testing.expectEqual(@as(i32, 100), w4.h);
    try testing.expectEqual(y0 - 10, w4.y);
    // The middle of the client is no border: no sizing pointer.
    _ = try pg.render(0);
    f = frame(&pg, w4.id).?;
    _ = pg.pointer_move(f.x + @divFloor(f.w, 2), f.y + @divFloor(f.h, 2));
    try testing.expectEqual(pointer.Cursor.default, pg.cursor());
}

test "host: the tag of a host window of the host reads host on the shadow of the bevel, with a tooltip (HW1, HW7)" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene(preset("host").?);
    var c = try pg.render(0);
    // The window 0 of the preset: a host window of the host with three
    // tabs, with the focus; the window 2 is a host window of the sandbox.
    const win0 = pg.scene.windows.items[0];
    const win2 = pg.scene.windows.items[2];
    try testing.expect(draw.sandbox_of(&pg.cfg, win0) == null);
    try testing.expect(draw.hosted(&pg.cfg, win0));
    try testing.expectEqualStrings("host", draw.cgroup_of(&pg.cfg, win0));
    try testing.expect(!tabs_zig.can_merge(draw.cgroup_of(&pg.cfg, win0), draw.cgroup_of(&pg.cfg, win2)));
    // The region of the tag names it "host"; inside its left padding, at
    // the middle of the caption, the shadow of the bevel of the host theme.
    var named = false;
    for (c.regions.items) |r| if (mem.indexOf(u8, r.label, "sandbox tag \"host\"") != null) {
        named = true;
    };
    try testing.expect(named);
    const tag = hit_rect(c, .tag, win0.id, null).?;
    const shadow = draw.bevel_of(&pg.cfg, pg.themes.get(pg.cfg.host_theme_name()), true).shadow;
    try testing.expectEqual(shadow, c.color_at(tag.x + 1, tag.y + @divFloor(tag.h, 2)));
    // The tag of the sandbox has the color of the sandbox, dim: the window
    // 0 has the focus.
    const tag2 = hit_rect(c, .tag, win2.id, null).?;
    try testing.expectEqual(sandbox_zig.dim(state_zig.Config.color(pg.cfg.sandbox_color, 0)), c.color_at(tag2.x + 1, tag2.y + @divFloor(tag2.h, 2)));
    // The pointer on the tag "host": the tooltip of the host.
    try testing.expect(pg.demo("hover", "tag:0"));
    c = try pg.render(0);
    var found = false;
    for (c.regions.items) |r| if (mem.eql(u8, r.label, "tooltip")) {
        found = true;
    };
    try testing.expect(found);
}

test "demo: the hover of a tag and a drag from the URL" {
    var pg = try test_playground();
    defer pg.deinit();
    _ = try pg.render(0);
    try testing.expect(pg.demo("hover", "tag:0"));
    try testing.expect(pg.ps.hover != null);
    try testing.expectEqual(pg.scene.windows.items[0].id, pg.ps.hover.?.win);
    _ = try pg.render(0);
    // The tooltip of the tag is on the screen.
    var found = false;
    for (pg.last.?.c.regions.items) |r| if (mem.eql(u8, r.label, "tooltip")) {
        found = true;
    };
    try testing.expect(found);
    try testing.expect(pg.demo("drag", "0:1@640,300"));
    try testing.expect(pg.ps.drag.?.started);
    try testing.expect(!pg.demo("drag", "9:1@640,300"));
    try testing.expect(!pg.demo("hover", "tag:x"));
}

test "a bad scene keeps the scene and tells the error; the presets load" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene("{");
    try testing.expect(pg.scene_error != null);
    try testing.expect(pg.scene.windows.items.len > 0);
    try pg.set_scene(preset("splits").?);
    try testing.expect(pg.scene_error == null);
    try testing.expect(pg.scene.windows.items[0].tree.* == .split);
    _ = try pg.render(0);
    try pg.set_scene(preset("splits-fullscreen").?);
    _ = try pg.render(0);
    try pg.set_scene(preset("fullscreen").?);
    _ = try pg.render(0);
    try pg.set_scene(preset("host").?);
    _ = try pg.render(0);
    try testing.expect(preset("nope") == null);
}

test "activity: a busy tab shows the spinner, a tab with activity blinks, a tag with activity blinks (AC8, AC9)" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene(preset("activity").?);
    pg.cfg.activity_tags = "3";
    const c = try pg.render(0);
    // The tag 3 has the accent color in the phase on.
    const tag = region_ending(c, "tag 3 (activity)").?.rect;
    try testing.expectEqual(@as(u32, 0xf29718ff), c.color_at(tag.x + 1, 1));
    // The busy tab (the first tab of the first window) has no icon region
    // drawn by the icon theme, but pixels of the spinner: a color that is
    // neither the face nor the text, in the place of the icon.
    var first: ?canvas_zig.Rect = null;
    const win = pg.scene.windows.items[0];
    for (c.regions.items) |r| {
        const h = r.hit orelse continue;
        if (h.kind == .tab and h.win == win.id and h.tab == 0) first = r.rect;
    }
    try testing.expect(first != null);
    var distinct: usize = 0;
    const face = c.color_at(first.?.x + 2, first.?.y + 2);
    var x = first.?.x + 4;
    while (x < first.?.x + 22) : (x += 1) {
        var y = first.?.y;
        while (y < first.?.y + first.?.h) : (y += 1) {
            if (c.color_at(x, y) != face) distinct += 1;
        }
    }
    try testing.expect(distinct > 20);
    // The tab with activity (the second one, inactive) has the plain face
    // in the phase on, as the active tab.
    var second: ?canvas_zig.Rect = null;
    var third: ?canvas_zig.Rect = null;
    for (c.regions.items) |r| {
        const h = r.hit orelse continue;
        if (h.kind == .tab and h.win == win.id and h.tab == 1) second = r.rect;
        if (h.kind == .tab and h.win == win.id and h.tab == 2) third = r.rect;
    }
    try testing.expectEqual(c.color_at(third.?.x + 3, third.?.y + 4), c.color_at(second.?.x + 3, second.?.y + 4));
}

test "hints: the elements of the screen get labels; the keys of a tab show its window (KH4 to KH8)" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_state("{\"output_width\": 1280, \"output_height\": 720}");
    try pg.set_scene(presets.get("hints").?);
    _ = pg.hints_toggle();
    _ = try pg.render(0);
    const items = pg.hint_items;
    try testing.expect(items.len > hint_labels.keys);
    // Each element has a label; the tabs have digits, the others not.
    var tabs: usize = 0;
    for (items) |it| {
        try testing.expect(it.label.len > 0);
        try testing.expectEqual(it.element.kind == .tab, it.label.digits);
        if (it.element.kind == .tab) tabs += 1;
    }
    try testing.expectEqual(8, tabs);
    // The widgets in the dense cells have labels of two keys.
    var long: usize = 0;
    for (items) |it| if (!it.label.digits and it.label.len == 2) {
        long += 1;
    };
    try testing.expect(long > 0);

    // The digit of the second tab of the first pane (the tabs of the pane
    // in the order of reading: the pane at the top left first).
    const alphabet: hint_labels.Alphabet = .{};
    const second = for (items) |it| {
        if (it.element.kind == .tab and it.element.place == 1 and it.element.pane_x < 100 and it.element.pane_y < 100) break it;
    } else return error.TestUnexpectedResult;
    var buf: [hint_labels.max_len]u8 = undefined;
    try testing.expectEqualStrings("2", alphabet.text(&second.label, &buf));
    // A key that continues no label does nothing; then the digit clicks.
    const win_id = pg.scene.windows.items[0].id;
    try testing.expectEqual(0, pg.hints_key('!'));
    try testing.expect(pg.hints != null);
    const flags = pg.hints_key('2');
    try testing.expect(flags & 2 != 0);
    try testing.expect(pg.hints == null);
    const win = pg.scene.window_by_id(win_id).?;
    try testing.expectEqualStrings("Inbox — Brave", Scene.active_tab(win).title);
}

test "hints: the URL state shows the labels that start with the typed keys" {
    var pg = try test_playground();
    defer pg.deinit();
    try pg.set_scene(presets.get("hints").?);
    try testing.expect(pg.demo("hints", "on"));
    try testing.expect(pg.hints.?.len == 0);
    try testing.expect(pg.demo("hints", "q"));
    try testing.expectEqualStrings("q", pg.hints.?.slice());
    _ = pg.hints_key(27);
    try testing.expect(pg.hints == null);
}
