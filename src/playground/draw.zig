//! The screen of the playground: the desktop, the windows (the raised border
//! of border_strips.zig, the title bar of title_row.zig, the tab bar of
//! tab_row.zig, the panes of split_tree.zig, the label of the sandbox), the
//! bar (the tags with tag_mark.zig, the widgets as an approximation, the
//! title or the tabs of the window of the bar: the maximized one, else the
//! focused one, BR12), the notifications (the files
//! notify_*.zig, as notify/view.zig draws them) and the overlay of the
//! pointer (a dragged tab and its drop, a tooltip). The files of src/lib/
//! give the pixels; this file gives them the values of the scene and of the
//! controls, as window.zig, bar.zig and notify/view.zig do in src/wm/.
//!
//! The coordinates of the scene are logical pixels; the canvas has physical
//! pixels (`l2p`). The regions of the canvas name each part for the
//! inspector, and give the pointer its hits (pointer.zig).

const std = @import("std");
const mem = std.mem;
const Allocator = mem.Allocator;

const decoration = @import("lib").decoration;
const activity = @import("lib").activity;
const tab_bar = @import("lib").tabs.tab_bar;
const tab_row = @import("lib").tabs.tab_row;
const tabs_zig = @import("lib").tabs;
const title_row = @import("lib").decoration.title_row;
const palette = @import("lib").theme.palette;
const hint_labels = @import("lib").hints.labels;
const hint_box = @import("lib").hints.hint_box;
const border_strips = @import("lib").decoration.border_strips;
const sandbox = @import("lib").sandbox;
const tag_mark = @import("lib").bar.tag_mark;
const notify_constants = @import("lib").notify.constants;
const notify_colors = @import("lib").notify.colors;
const notify_frame = @import("lib").notify.frame;
const notify_buttons = @import("lib").notify.buttons;
const notify_progress = @import("lib").notify.progress;
const notify_text = @import("lib").notify.text;

const scene_zig = @import("scene.zig");
const split_tree = @import("lib").tabs.split_tree;
const state_zig = @import("state.zig");
const themes_zig = @import("themes.zig");
const font_zig = @import("font.zig");
const canvas_zig = @import("canvas.zig");
const pointer_zig = @import("pointer.zig");

const Scene = scene_zig.Scene;
const Tree = scene_zig.Tree;
const Window = scene_zig.Window;
const Pane = scene_zig.Pane;
const Config = state_zig.Config;
const Canvas = canvas_zig.Canvas;
const Hit = canvas_zig.Hit;
const Rect = canvas_zig.Rect;


/// The values of a frame.
pub const Ctx = struct {
    /// The memory of the frame.
    frame: Allocator,
    cfg: *const Config,
    sc: *Scene,
    c: *Canvas,
    font: *font_zig.Font,
    bold: *font_zig.Font,
    /// The colors of the GTK themes of the host and of the sandbox.
    host: *const themes_zig.Colors,
    sb: *const themes_zig.Colors,
    scale: u32,
    blink_on: bool,
    clock: i64,
    /// The height of the bar, in logical pixels; 0 without the bar.
    bar_h: i32,
    ps: *const pointer_zig.State,

    pub fn l2p(self: *const Ctx, v: i32) i32 {
        return @divFloor(v * @as(i32, @intCast(self.scale)), 120);
    }

    pub fn p2l(self: *const Ctx, v: i32) i32 {
        return @divFloor(v * 120, @as(i32, @intCast(self.scale)));
    }

    /// The physical size of a logical pixel of a bitmap (the close button).
    pub fn unit(self: *const Ctx) i32 {
        return @intCast(@max(1, self.scale / 120));
    }

    /// notify/view.zig: px().
    pub fn px(self: *const Ctx, v: i32) i32 {
        return @max(1, self.l2p(v));
    }

    fn print(self: *const Ctx, comptime fmt: []const u8, args: anytype) []const u8 {
        return std.fmt.allocPrint(self.frame, fmt, args) catch "";
    }
};


/// A rectangle in logical pixels.
pub const LRect = struct { x: i32, y: i32, w: i32, h: i32 };


/// The sandbox of a window, for the drawing.
pub const SandboxInfo = struct {
    name: []const u8,
    color: u32,
    warning: bool,
    /// The lines of the tooltip of its tag. null: the lines of the
    /// playground.
    info: ?[]const []const u8,

    pub fn tag(self: SandboxInfo) tab_row.Sandbox {
        return .{ .name = self.name, .color = self.color, .warning = self.warning };
    }
};

const sandbox_palette = [_]u32{ 0x7a3e9dff, 0x2f6f3fff, 0x9a5b12ff, 0x3b5fa0ff, 0x8a2f5bff };

/// The sandbox of `win`: the sandbox of the controls, or a named one with
/// its color (or a color from its name).
pub fn sandbox_of(cfg: *const Config, win: *const Window) ?SandboxInfo {
    switch (win.sandbox) {
        .none => return null,
        .controls => return .{
            .name = cfg.sandbox_name,
            .color = Config.color(cfg.sandbox_color, 0x808080ff),
            .warning = cfg.sandbox_warning,
            .info = null,
        },
        .named => |n| {
            var hash: u32 = 0;
            for (n.name) |ch| hash = hash *% 31 +% ch;
            return .{
                .name = n.name,
                .color = n.color orelse sandbox_palette[hash % sandbox_palette.len],
                .warning = n.warning,
                .info = n.info,
            };
        },
    }
}

/// The cgroup of a window: the windows of one cgroup can be the tabs of one
/// host window. The windows of the host have the key of tabs.zig (HW1).
pub fn cgroup_of(cfg: *const Config, win: *const Window) []const u8 {
    return if (sandbox_of(cfg, win)) |s| s.name else tabs_zig.host_key;
}

/// The window is a host window (HW1): server side decorations, in a
/// sandbox or on the host (`group_host`, on by default as in kwm): it takes
/// drops, and its tabs can leave it.
pub fn hosted(cfg: *const Config, win: *const Window) bool {
    return win.decorations == .ssd and (win.sandbox != .none or cfg.group_host);
}

/// The text of the label and of the tag of a sandbox.
pub fn label_text(ctx: *const Ctx, sb: SandboxInfo) []const u8 {
    return if (sb.warning) ctx.print("!!! {s}", .{sb.name}) else sb.name;
}

/// The tag of the tab bar of a host window, or the name in the title bar of
/// a window of a sandbox (tab_tag and title_sandbox of window.zig of kwm):
/// the name of the sandbox `sb` on its color, or "host" on the shadow of the
/// bevel for a host window of the host (HW7). null: no sandbox, and not a
/// host window.
pub fn tab_tag(ctx: *const Ctx, win: *const Window, sb: ?SandboxInfo) ?tab_row.Sandbox {
    if (sb) |s| return .{ .name = label_text(ctx, s), .color = s.color, .warning = s.warning };
    if (hosted(ctx.cfg, win)) return .{ .name = tabs_zig.host_key, .color = 0, .host = true };
    return null;
}

/// A host window has a tab bar (HW7), 23 px tall, also with one tab: the
/// lone tab shows as a tab, so its drag and its drops are those of a tab,
/// as in kwm. Another window has the title bar of 19 px.
pub fn has_tab_bar(cfg: *const Config, win: *const Window) bool {
    return hosted(cfg, win);
}

/// The logical heights of the caption and of the title bar of a window.
pub fn caption_of(cfg: *const Config, win: *const Window) i32 {
    return if (has_tab_bar(cfg, win)) tab_bar.caption_height else decoration.caption_height;
}

pub fn title_height(cfg: *const Config, win: *const Window) i32 {
    return caption_of(cfg, win) + (decoration.height - decoration.caption_height);
}

/// decoration.zig: has_title_bar (`maximized` is also fills_output and
/// fullscreen in the playground).
pub fn has_title_bar(win: *const Window) bool {
    return win.decorations == .ssd and !win.maximized;
}

/// bar.zig (window.bar_shows_title): the bar shows this window in its title
/// area: it is the window of the bar (`bar_window`, BR12), and the bar
/// shows a title.
pub fn bar_shows_window(ctx: *const Ctx, win: *const Window) bool {
    if (!ctx.cfg.bar_show or !ctx.cfg.bar_title) return false;
    const shown = bar_window(ctx.sc) orelse return false;
    return shown == win;
}

/// The place of the client of a window (logical pixels). A maximized window
/// fills the output below the bar.
pub fn window_rect(ctx: *const Ctx, win: *const Window) LRect {
    if (!win.maximized) return .{ .x = win.x, .y = win.y, .w = win.w, .h = win.h };
    return .{ .x = 0, .y = ctx.bar_h, .w = ctx.cfg.output_width, .h = ctx.cfg.output_height - ctx.bar_h };
}

/// bar.zig: the height of the bar in physical pixels: the font, at least
/// min_height, and with `tabs.enabled` at least the title bar of a host
/// window.
pub fn bar_height_px(cfg: *const Config, scale: u32, font_height: i32) i32 {
    var h = @max(font_height, l2p_(cfg.bar_min_height, scale));
    if (cfg.bar_tab_height) h = @max(h, l2p_(tab_bar.height, scale));
    return h;
}

/// The height of the bar in logical pixels; 0 without the bar.
pub fn bar_height(cfg: *const Config, scale: u32, font_height: i32) i32 {
    if (!cfg.bar_show) return 0;
    return @divFloor(bar_height_px(cfg, scale, font_height) * 120, @as(i32, @intCast(scale)));
}

fn l2p_(v: i32, scale: u32) i32 {
    return @divFloor(v * @as(i32, @intCast(scale)), 120);
}

/// The colors of the raised border of a window of the theme `map`: the keys
/// of mzde (palette.GtkColorNames), over the bevel of the configuration
/// (`.outline` of the controls: `none` is the value of mzde).
pub fn bevel_of(cfg: *const Config, map: *const themes_zig.Colors, focused: bool) palette.Bevel {
    const base: palette.Bevel = if (focused) .{ .outline = 0x000080ff } else .{};
    var r = palette.bevel(map, palette.GtkColorNames{}, base, focused);
    if (cfg.outline == .none) r.outline = 0;
    return r;
}


// The screen.

pub fn render(ctx: *Ctx) !void {
    const c = ctx.c;
    const W = ctx.l2p(ctx.cfg.output_width);
    const H = ctx.l2p(ctx.cfg.output_height);

    // The desktop: desktop_color of the host theme (background_gtk_color).
    c.begin_surface("desktop", 0, 0, W, H, null);
    c.fill(0, 0, W, H, ctx.host.get("desktop_color") orelse 0x29272bff);
    c.end_surface();

    // The tiled windows (a maximized window is one, WS8) in the order of
    // the scene, then the floating windows above all of them (WS1, WS15):
    // the focus raises a window within its layer only, as the place of a
    // window below the layer marker does in kwm (context.render_windows).
    for (ctx.sc.windows.items, 0..) |win, i| if (!win.floating) try draw_window(ctx, win, i);
    for (ctx.sc.windows.items, 0..) |win, i| if (win.floating) try draw_window(ctx, win, i);

    var bar_h_logical: i32 = 0;
    if (ctx.cfg.bar_show) bar_h_logical = try draw_bar(ctx);

    var y = bar_h_logical + notify_constants.gap;
    for (ctx.sc.notifications.items, 0..) |*n, i| {
        y += try draw_notification(ctx, n, i, y) + notify_constants.gap;
    }
    try draw_overlay(ctx);
}


// The windows.

/// Where the row of tabs of a pane is: in the title bar of the window
/// (`title`), nowhere (`none`: a window of one pane without title bar shows
/// its tabs in the bar), at the top of the place of the pane, or at its
/// bottom (`split_tabs`: the tabs hang below the client, upside down).
const Row = enum { title, none, top, bottom, bar };

const Slot = struct {
    pane: *Pane,
    rect: LRect,
    /// The place of the client: the pane without its row.
    client: LRect,
    row: Row,
};

const Layout = struct {
    panes: []Slot,
    bands: []Tree.Band,
};

/// The places of the panes of a window in its client area `r` (logical
/// pixels), and of their rows of tabs (HW16): a pane of the top row of a
/// host window with a title bar has its row there; a window of one pane
/// has no other row (a maximized window shows its tabs in the bar); every
/// other pane has a row inside its place, at its top, or at its bottom
/// with `split_tabs = bottom` (a tab bar only: a title bar stays at the
/// top); the panes of the top row of a maximized host window have their
/// rows in the bar (HW20, `.bar`).
fn window_layout(ctx: *Ctx, win: *Window, r: LRect, title: bool) !Layout {
    const split = win.tree.* == .split;
    const in_bar = split and win.maximized and has_tab_bar(ctx.cfg, win);
    var slots: std.ArrayListUnmanaged(Tree.Slot) = .empty;
    var bands: std.ArrayListUnmanaged(Tree.Band) = .empty;
    try Tree.slots(win.tree, .{ .x = r.x, .y = r.y, .w = r.w, .h = r.h }, if (split) split_tree.split_width else 0, &slots, &bands, ctx.frame);
    const th = title_height(ctx.cfg, win);
    const below: Row = if (ctx.cfg.split_tabs == .bottom and has_tab_bar(ctx.cfg, win)) .bottom else .top;
    const panes = try ctx.frame.alloc(Slot, slots.items.len);
    for (slots.items, panes) |s, *q| {
        const rect: LRect = .{ .x = s.rect.x, .y = s.rect.y, .w = s.rect.w, .h = s.rect.h };
        const row: Row = if (title and rect.y == r.y) .title else if (!split) .none else if (in_bar and rect.y == r.y) .bar else below;
        const inner_h = @max(0, rect.h - th);
        q.* = .{
            .pane = s.pane,
            .rect = rect,
            .client = switch (row) {
                .top => .{ .x = rect.x, .y = rect.y + th, .w = rect.w, .h = inner_h },
                .bottom => .{ .x = rect.x, .y = rect.y, .w = rect.w, .h = inner_h },
                .title, .none, .bar => rect,
            },
            .row = row,
        };
    }
    return .{ .panes = panes, .bands = bands.items };
}

/// A window: the raised border, the title bar (a row for each pane of the
/// top row), the panes (the client of the active tab of each, with a row
/// inside the panes that have none in the title bar or the bar), the bands
/// between the panes, and the label.
fn draw_window(ctx: *Ctx, win: *Window, index: usize) !void {
    const c = ctx.c;
    const cfg = ctx.cfg;
    const sb = sandbox_of(cfg, win);
    const map = if (sb != null) ctx.sb else ctx.host;
    const focused = win.focused;
    const ssd = win.decorations == .ssd;
    // kwm: a maximized window, or a window that fills the output, has no
    // border and no title bar; the bar shows its title (or its tabs).
    const full = win.maximized;
    const r = window_rect(ctx, win);
    const title = ssd and !full;
    const top: i32 = if (title) title_height(cfg, win) else 0;
    const border: i32 = if (full) 0 else cfg.border_width;
    const tab = Scene.active_tab(win);
    const name = ctx.print("window {d} \"{s}\"{s}", .{ index, tab.title, if (full) " (fills the output)" else "" });
    const bv = bevel_of(cfg, map, focused);
    // A window with client side decorations: GTK draws its frame. With the
    // raised style, kwm draws only the outline (refer to csd_margin).
    const draw_border = ssd or cfg.border_style == .flat;
    const bx = r.x - border;
    const by = r.y - border - top;
    const bw = r.w + 2 * border;
    const bh = r.h + top + 2 * border;
    const lay = try window_layout(ctx, win, r, title);

    c.begin_surface(name, ctx.l2p(bx), ctx.l2p(by), ctx.l2p(bw), ctx.l2p(bh), .{ .kind = .window, .win = win.id });
    if (draw_border and border > 0) {
        for (0..border_strips.count) |i| {
            const kind: border_strips.Kind = @enumFromInt(i);
            const strip = if (cfg.border_style == .raised)
                border_strips.raised(kind, r.w, r.h, border, top, bv.outline != 0, bv)
            else
                border_strips.flat(kind, r.w, r.h, border, top, Config.color(if (focused) cfg.flat_focus else cfg.flat_unfocus, 0));
            const s = strip orelse continue;
            // The strips have logical sizes: the compositor scales them.
            const x0 = ctx.l2p(s.x);
            const y0 = ctx.l2p(s.y);
            const w0 = ctx.l2p(s.x + s.width) - x0;
            const h0 = ctx.l2p(s.y + s.height) - y0;
            c.region(ctx.print("border › {s}", .{@tagName(kind)}), x0, y0, w0, h0, null);
            c.fill(x0, y0, w0, h0, s.color);
        }
    }
    c.end_surface();

    // The panes: the client of the active tab of each one, and its row of
    // tabs when the title bar and the bar have none.
    const bg = map.get("active_color_2") orelse 0xd4d0c8ff;
    const fg = notify_colors.contrast(bg);
    for (lay.panes, 0..) |q, k| {
        const t = q.pane.active_tab() orelse scene_zig.Tab{};
        const cl = q.client;
        const which = if (lay.panes.len > 1) ctx.print(" › pane {d}", .{k}) else "";
        c.begin_surface(ctx.print("{s}{s} › client", .{ name, which }), ctx.l2p(cl.x), ctx.l2p(cl.y), ctx.l2p(cl.w), ctx.l2p(cl.h), .{ .kind = .client, .win = win.id, .pane = q.pane.id });
        c.fill(0, 0, ctx.l2p(cl.w), ctx.l2p(cl.h), bg);
        for (t.content, 0..) |line, i| {
            draw_content_line(ctx, win, q.pane.id, line, ctx.l2p(8), ctx.l2p(8) + @as(i32, @intCast(i)) * line_height(ctx), fg, bv);
        }
        c.end_surface();
        if (q.row == .top or q.row == .bottom) draw_pane_row(ctx, win, index, q, k, name, map, bv);
    }
    for (lay.bands) |band| draw_band(ctx, win, band, r, top, name, bv);

    if (title) {
        draw_title_bar(ctx, win, index, name, map, bv, sb, lay);
    } else if (sb) |s| if (cfg.label and !(full and bar_shows_window(ctx, win))) {
        // sandbox_name_in_bar: no label while the bar shows the window.
        draw_label(ctx, r, win, name, border, s);
    };
}

/// The height of a line of the content of a client: a widget is higher
/// than the text.
fn line_height(ctx: *const Ctx) i32 {
    return ctx.font.height() + 4 * ctx.unit();
}

/// A line of the content of a client: the text, and a raised button for
/// each `[label]` in it, as the widget of a GTK program that the
/// accessibility bus gives (KH9).
fn draw_content_line(ctx: *Ctx, win: *const Window, pane: u32, line: []const u8, x0: i32, y: i32, fg: u32, bv: palette.Bevel) void {
    const c = ctx.c;
    const p = ctx.unit();
    var x = x0;
    var rest = line;
    while (rest.len > 0) {
        const open = mem.indexOfScalar(u8, rest, '[') orelse rest.len;
        const close = if (open < rest.len) mem.indexOfScalarPos(u8, rest, open, ']') else null;
        const text_end = if (close != null) open else rest.len;
        if (text_end > 0) x += c.text(rest[0..text_end], x, y + 2 * p, fg);
        const cl = close orelse break;
        const label = rest[open + 1 .. cl];
        const w = c.text_width(label) + 8 * p;
        const h = ctx.font.height() + 4 * p;
        c.fill(x, y, w, h, bv.shadow);
        c.fill(x, y, w - p, h - p, bv.highlight);
        c.fill(x + p, y + p, w - 2 * p, h - 2 * p, bv.face);
        _ = c.text(label, x + 4 * p, y + 2 * p, fg);
        c.region(ctx.print("widget \"{s}\"", .{label}), x, y, w, h, .{ .kind = .widget, .win = win.id, .pane = pane });
        x += w + 2 * p;
        rest = rest[cl + 1 ..];
    }
}

/// The band between the two sides of a split, the split bar (HW15): an
/// etched line in the face (refer to split_tree.band_fills), or the flat
/// face with the control. Between two panes of the top row it goes up
/// through the title bar (`top`) with the same look (draw_title_bar leaves
/// the columns between its rows to it). A drag of the band changes the
/// ratio of the split; the pointer on it is a sizing pointer.
fn draw_band(ctx: *Ctx, win: *Window, band: Tree.Band, r: LRect, top: i32, name: []const u8, bv: palette.Bevel) void {
    const c = ctx.c;
    const p = ctx.unit();
    const through: i32 = if (band.layout == .horizontal and band.rect.y == r.y) top else 0;
    const x = ctx.l2p(band.rect.x);
    const y = ctx.l2p(band.rect.y - through);
    const w = ctx.l2p(band.rect.w);
    const h = ctx.l2p(band.rect.h + through);
    c.begin_surface(ctx.print("{s} › band of a {s} split (the split bar)", .{ name, @tagName(band.layout) }), x, y, w, h, .{
        .kind = .band,
        .win = win.id,
        .band = .{ .split = band.split.id(), .layout = band.layout, .box = .{ .x = band.box.x, .y = band.box.y, .w = band.box.w, .h = band.box.h } },
    });
    defer c.end_surface();
    if (ctx.cfg.split_border == .flat) {
        c.fill(0, 0, w, h, bv.face);
        return;
    }
    for (split_tree.band_fills(band.layout, w, h, p)) |f| {
        c.fill(f.x, f.y, f.w, f.h, switch (f.part) {
            .face => bv.face,
            .highlight => bv.highlight,
            .shadow => bv.shadow,
        });
    }
}

/// The row of a pane below the top row (HW16), inside its place, at its
/// top, or at its bottom with the tabs upside down (`q.row`).
fn draw_pane_row(ctx: *Ctx, win: *Window, index: usize, q: Slot, k: usize, name: []const u8, map: *const themes_zig.Colors, bv: palette.Bevel) void {
    const th = title_height(ctx.cfg, win);
    const active_row = win.focused and q.pane == Scene.focused_pane(win);
    const side: tab_bar.Side = if (q.row == .bottom) .bottom else .top;
    const y = if (side == .bottom) q.rect.y + q.rect.h - th else q.rect.y;
    draw_row(ctx, win, index, q.pane, ctx.l2p(q.rect.x), ctx.l2p(y), ctx.l2p(q.rect.w), ctx.l2p(th), ctx.l2p(caption_of(ctx.cfg, win)), map, bv, null, active_row, side, ctx.print("{s} › pane {d} › row", .{ name, k }));
}

/// The title bar of a window (DC2) or of a host window (HW7): a row for
/// each pane of the top row of the window, over the width of the pane (its
/// caption in the active colors when the pane has the focus), with the tag
/// or the name of the sandbox in the first row. The columns between the
/// rows are the bands between the panes, which draw_band draws up through
/// the title bar.
fn draw_title_bar(ctx: *Ctx, win: *Window, index: usize, name: []const u8, map: *const themes_zig.Colors, bv: palette.Bevel, sb: ?SandboxInfo, lay: Layout) void {
    const c = ctx.c;
    const w = ctx.l2p(win.w);
    const th = title_height(ctx.cfg, win);
    const h = ctx.l2p(th);
    const caption = ctx.l2p(caption_of(ctx.cfg, win));
    const abs_x = ctx.l2p(win.x);
    const abs_y = ctx.l2p(win.y - th);
    const fp = Scene.focused_pane(win);
    const tag = tab_tag(ctx, win, sb);

    c.begin_surface(ctx.print("{s} › title bar", .{name}), abs_x, abs_y, w, h, null);
    defer c.end_surface();
    var rows: usize = 0;
    for (lay.panes) |q| {
        if (q.row == .title) rows += 1;
    }
    var k: usize = 0;
    for (lay.panes) |q| {
        if (q.row != .title) continue;
        const x0 = ctx.l2p(q.rect.x - win.x);
        const xe = ctx.l2p(q.rect.x + q.rect.w - win.x);
        const active_row = win.focused and q.pane == fp;
        const label = if (rows > 1) ctx.print("row of pane {d}", .{k}) else "row";
        draw_row(ctx, win, index, q.pane, abs_x + x0, abs_y, xe - x0, h, caption, map, bv, if (k == 0) tag else null, active_row, .top, label);
        k += 1;
    }
}

/// A row of a window at (`abs_x`, `abs_y`) of the screen, `w` x `h`: the
/// caption (the gradient of the title color), the line between it and the
/// client, and the tabs of `pane` (HW7: a host window shows its tabs, also
/// one tab, tab_row.zig; another window has the title bar of
/// title_row.zig). `tag`: the tag of the row (HW7), or the name of the
/// sandbox in a title bar (`tab_tag`); null: none.
/// `side`: a tab bar below the client (`.bottom`) is upside down: the line
/// in its first rows, the caption below, the tabs hanging from the line.
fn draw_row(
    ctx: *Ctx,
    win: *Window,
    index: usize,
    pane: *Pane,
    abs_x: i32,
    abs_y: i32,
    w: i32,
    h: i32,
    caption: i32,
    map: *const themes_zig.Colors,
    bv: palette.Bevel,
    tag: ?tab_row.Sandbox,
    active_row: bool,
    side: tab_bar.Side,
    label: []const u8,
) void {
    const c = ctx.c;
    const colors = palette.title_colors(map, active_row);
    c.begin_surface(label, abs_x, abs_y, w, h, null);
    defer c.end_surface();
    const tabs = hosted(ctx.cfg, win);
    std.debug.assert(tabs or side == .top);
    const caption_y: i32 = if (side == .bottom) h - caption else 0;
    const line_y: i32 = if (side == .bottom) 0 else caption;
    // The caption: fill_caption draws from the row 0 of its canvas; a
    // surface puts it at its rows of the row (a surface is at a place of
    // the screen).
    c.begin_surface("caption", abs_x, abs_y + caption_y, w, caption, .{ .kind = .titlebar, .win = win.id, .pane = pane.id });
    title_row.fill_caption(c, 0, w, caption, colors);
    c.end_surface();
    // The line between the caption and the client: the face for a title
    // bar; for a tab bar the edge of the page: the top edge (the highlight)
    // below the tabs, or the bottom edge (the shadow) above them.
    const line_name = if (!tabs) "line below the caption (face)" else if (side == .top) "top edge of the page (highlight)" else "bottom edge of the page (shadow)";
    c.region(line_name, 0, line_y, w, h - caption, null);
    c.fill(0, line_y, w, h - caption, if (!tabs) bv.face else if (side == .top) bv.highlight else bv.shadow);
    if (tabs) {
        const band_top = ctx.l2p(tab_bar.tab_top);
        draw_tabs(ctx, win, pane, tag, active_row, colors, bv, 0, w - ctx.l2p(decoration.button_margin), 0, w, .{
            .top = band_top - ctx.l2p(tab_bar.selected_rise),
            .band_top = band_top,
            .edge = caption,
            .bottom = h,
            .side = side,
        });
    } else {
        draw_title(ctx, win, index, pane, w, caption, tag, active_row, colors, bv);
    }
}

/// The title bar of a window that is in no host window (DC2, DC4):
/// title_row.zig, and the regions of its parts.
fn draw_title(ctx: *Ctx, win: *Window, index: usize, pane: *Pane, w: i32, caption: i32, tag: ?tab_row.Sandbox, focused: bool, colors: palette.TitleColors, bv: palette.Bevel) void {
    const c = ctx.c;
    const tab = pane.active_tab() orelse scene_zig.Tab{};
    const id = ctx.print("w{d}", .{index});
    const icon = ctx.cfg.title_bar_icon and tab.app != null;
    const name_rect = title_row.draw(c, .{
        .width = w,
        .caption = caption,
        .scale = ctx.scale,
        .focused = focused,
        .title = tab.title,
        .app_id = if (icon) tab.app else null,
        .sandbox = tag,
        .colors = colors,
        .bevel = bv,
        .pressed = ctx.ps.is_pressed(id),
        .spinner = if (tab.busy) spinner_frame(ctx) else null,
    });
    const text_x = ctx.l2p(decoration.title_x(icon or tab.busy));
    const text_y = @divFloor(caption - ctx.font.height(), 2);
    if (tab.title.len > 0) c.region("title", text_x, text_y, ctx.font.text_width(tab.title), ctx.font.height(), null);
    if (name_rect) |nr| c.region("sandbox name", nr.x, nr.y, nr.width, nr.height, .{ .kind = .tag, .win = win.id, .pane = pane.id });
    const p = ctx.unit();
    const button_x = w - ctx.l2p(decoration.button_margin) - decoration.button_width * p;
    const button_y = @divFloor(caption - decoration.button_height * p, 2);
    if (button_x >= 0) {
        c.region("close button", button_x, button_y, decoration.button_width * p, decoration.button_height * p, .{ .kind = .close, .win = win.id, .press = id });
    }
}

/// The bright ball of the spinners (AC8): it goes around with `animate`,
/// else it stays at the third ball.
fn spinner_frame(ctx: *const Ctx) usize {
    return if (ctx.cfg.animate) activity.spinner_frame(@intCast(@max(0, ctx.clock))) else 2;
}

/// The phase of the blink of the tabs with activity (AC9): it changes with
/// `animate`, else it shows the full look.
fn activity_blink(ctx: *const Ctx) bool {
    return if (ctx.cfg.animate) activity.blink_on(@intCast(@max(0, ctx.clock))) else true;
}

/// The hover of the row of `pane`, for tab_row.zig.
fn row_hover(ctx: *const Ctx, win: *const Window, pane: *const Pane) tab_row.Hover {
    const h = ctx.ps.hover orelse return .none;
    if (h.win != win.id or h.pane != pane.id) return .none;
    return switch (h.kind) {
        .tag => .tag,
        .tab => .{ .tab = h.tab orelse 0 },
        .close => .close,
    };
}

/// The tag and the tabs of `pane` from `x0` to `x1` of the current surface
/// (tab_row.zig: a title bar, a row inside a pane, or the bar for a window
/// without title bar), over the caption from `caption_x0` to `caption_x1`,
/// and the regions of the tag (`tag`: of the sandbox, or "host"), the tabs
/// and the close button of the active tab, and the place of the row for
/// the drops.
fn draw_tabs(
    ctx: *Ctx,
    win: *Window,
    pane: *Pane,
    tag: ?tab_row.Sandbox,
    focused: bool,
    colors: palette.TitleColors,
    bv: palette.Bevel,
    x0: i32,
    x1: i32,
    caption_x0: i32,
    caption_x1: i32,
    rows: tab_bar.Rows,
) void {
    const c = ctx.c;
    const items = pane.tabs.items.items;
    const tabs = ctx.frame.alloc(tab_row.Tab, items.len) catch return;
    for (items, tabs) |t, *tab| tab.* = .{ .title = t.title, .app_id = t.app, .busy = t.busy, .activity = t.activity };
    const active = @min(pane.tabs.active, items.len - 1);
    const pressed = if (ctx.ps.held) |held| held.win == win.id and held.pane == pane.id and held.tab == active and held.over else false;
    const hover = row_hover(ctx, win, pane);

    var layout: tab_row.Layout = .{};
    tab_row.draw(c, ctx.frame, .{
        .tabs = tabs,
        .active = active,
        .sandbox = tag,
        .focused = focused,
        .colors = colors,
        .bevel = bv,
        .hover = hover,
        .pressed = pressed,
        .icons = ctx.cfg.title_bar_icon,
        .scale = ctx.scale,
        .x0 = x0,
        .x1 = x1,
        .caption_x0 = caption_x0,
        .caption_x1 = caption_x1,
        .rows = rows,
        .spinner_frame = spinner_frame(ctx),
        .blink_on = activity_blink(ctx),
    }, &layout) catch return;

    if (layout.tag) |t| {
        // The tag takes the whole height of the caption for the pointer.
        const tr = rows.at_side(.{ .x = t.x, .y = 0, .width = t.width, .height = rows.edge });
        c.region(ctx.print("sandbox tag \"{s}\"{s}", .{ tag.?.name, if (hover == .tag) " (hover)" else "" }), tr.x, tr.y, tr.width, tr.height, .{ .kind = .tag, .win = win.id, .pane = pane.id });
    }
    for (layout.places.items, 0..) |place, i| {
        const is_active = i == active;
        const rect = tab_bar.tab_rect(place, is_active, layout.grow, rows);
        const hovered = hover == .tab and hover.tab == i;
        c.region(ctx.print("tab {d} \"{s}\"{s}{s}", .{ i, items[i].title, if (is_active) " (active)" else "", if (hovered) " (hover)" else "" }), rect.x, rect.y, rect.width, rect.height, .{
            .kind = .tab,
            .win = win.id,
            .pane = pane.id,
            .tab = i,
            .truncated = layout.cut.items[i],
        });
    }
    if (layout.close) |cl| {
        c.region(ctx.print("close button of the tab{s}", .{if (pressed) " (pressed)" else if (hover == .close) " (raised)" else ""}), cl.x, cl.y, cl.width, cl.height, .{ .kind = .close, .win = win.id, .pane = pane.id, .tab = active });
    }

    // The place of the row on the screen, and the span of the tabs, for
    // the drops.
    const n = layout.places.items.len;
    const lefts = ctx.frame.alloc(i32, n) catch return;
    const rights = ctx.frame.alloc(i32, n) catch return;
    const centers = ctx.frame.alloc(i32, n) catch return;
    for (layout.places.items, 0..) |place, i| {
        lefts[i] = c.ox + place.x;
        rights[i] = c.ox + place.x + place.width;
        centers[i] = c.ox + place.x + @divFloor(place.width, 2);
    }
    const tabs_rows = rows.at_side(.{ .x = 0, .y = rows.top, .width = 1, .height = rows.bottom - rows.top });
    const span = c.abs(0, tabs_rows.y, 1, tabs_rows.height);
    const caption_rows = rows.at_side(.{ .x = x0, .y = 0, .width = x1 - x0, .height = rows.edge });
    c.tabbars.append(ctx.frame, .{
        .win = win.id,
        .pane = pane.id,
        .rect = c.abs(caption_rows.x, caption_rows.y, caption_rows.width, caption_rows.height),
        .band_y0 = span.y,
        .band_y1 = span.y + span.h,
        .gap = layout.gap,
        .lefts = lefts,
        .rights = rights,
        .centers = centers,
    }) catch {};
}

/// sandbox_label.zig: draw(), at the top right corner.
fn draw_label(ctx: *Ctx, r: LRect, win: *Window, name: []const u8, inset: i32, sb: SandboxInfo) void {
    const c = ctx.c;
    const font = ctx.font;
    const text = label_text(ctx, sb);
    const pad_x = @divFloor(font.height(), 2);
    const pad_y = @max(1, @divFloor(font.height(), 8));
    const w = font.text_width(text) + 2 * pad_x;
    const h = font.height() + 2 * pad_y;
    const logical_w = ctx.p2l(w);
    const x = @max(-inset, r.w + inset - logical_w - 24);
    const y = -inset;
    const bg = if (win.focused or sb.warning) sb.color else sandbox.dim(sb.color);
    c.begin_surface(ctx.print("{s} › sandbox label", .{name}), ctx.l2p(r.x + x), ctx.l2p(r.y + y), w, h, null);
    defer c.end_surface();
    c.fill(0, 0, w, h, bg);
    _ = c.text(text, pad_x, pad_y, sandbox.text_color(bg));
}


// The bar.

/// bar.zig: the tags, the title and the widgets. Returns the logical
/// height.
fn draw_bar(ctx: *Ctx) !i32 {
    const c = ctx.c;
    const cfg = ctx.cfg;
    const font = ctx.font;
    const W = ctx.l2p(cfg.output_width);
    const h = bar_height_px(cfg, ctx.scale, font.height());
    const pad = font.height();
    const text_y = @divFloor(h - font.height(), 2);
    const fg = ctx.host.get("bar_text_color") orelse 0xa1a1a1ff;
    const bg = ctx.host.get("bar_color") orelse 0x000000ff;
    const select_fg = ctx.host.get("bar_selected_text_color") orelse 0xffffffff;
    const empty_fg = ctx.host.get("bar_empty_text_color") orelse 0x1d2023ff;

    c.begin_surface("bar", 0, 0, W, h, null);
    defer c.end_surface();
    c.fill(0, 0, W, h, bg);

    // The tags.
    var x: i32 = 0;
    var tags = mem.tokenizeAny(u8, cfg.tags, " \t");
    var i: i32 = 0;
    while (tags.next()) |label| : (i += 1) {
        const tw = font.text_width(label);
        const cell = @max(tw + pad, h);
        if (i + 1 == cfg.selected_tag) {
            // The square mark of a shown tag (bar.zig draw_tag_mark).
            const mark = tag_mark.place(font.height(), font.ascent(), ctx.unit());
            const side = @min(mark.side, cell);
            const left = x + @divFloor(cell - side, 2);
            c.fill(left, text_y + mark.top, side, side, select_fg);
            c.region(ctx.print("tag {s} (selected)", .{label}), x, 0, cell, h, null);
        } else if (tag_occupied(cfg.activity_tags, i + 1) and activity_blink(ctx)) {
            // A tag with a window with activity blinks in the accent color
            // (AC9, bar.zig draw_tags).
            const accent = Config.color(cfg.accent, 0xf29718ff);
            c.fill(x, 0, cell, h, accent);
            _ = c.text(label, x + @divFloor(cell - tw, 2), text_y, notify_colors.contrast(accent));
            c.region(ctx.print("tag {s} (activity)", .{label}), x, 0, cell, h, null);
        } else {
            const occupied = tag_occupied(cfg.occupied, i + 1);
            _ = c.text(label, x + @divFloor(cell - tw, 2), text_y, if (occupied) fg else empty_fg);
            c.region(ctx.print("tag {s}{s}", .{ label, if (occupied) "" else " (empty)" }), x, 0, cell, h, null);
        }
        x += cell;
    }
    const title_start = x;

    // The widgets at the right end. An approximation: "!" gives the class
    // "critical", "*" the class "accent", as badges.
    const Item = struct { text: []const u8, class: ?enum { critical, accent } };
    var items: std.ArrayListUnmanaged(Item) = .empty;
    var parts = mem.splitSequence(u8, cfg.widgets, "  ");
    while (parts.next()) |raw| {
        const t = mem.trim(u8, raw, " ");
        if (t.len == 0) continue;
        if (t[0] == '!') try items.append(ctx.frame, .{ .text = t[1..], .class = .critical }) else if (t[0] == '*') try items.append(ctx.frame, .{ .text = t[1..], .class = .accent }) else try items.append(ctx.frame, .{ .text = t, .class = null });
    }
    const gap = pad;
    const badge_pad = @divFloor(gap, 4);
    const widths = try ctx.frame.alloc(i32, items.items.len);
    var row_w: i32 = 0;
    for (items.items, widths, 0..) |it, *w, k| {
        w.* = font.text_width(it.text) + (if (it.class != null) 2 * badge_pad else 0);
        row_w += w.* + (if (k > 0) gap else 0);
    }
    const end_x = @max(title_start, W - row_w - pad);
    var wx = end_x + @divFloor(pad, 2);
    for (items.items, widths) |it, w| {
        if (it.class) |class| {
            const badge = Config.color(if (class == .critical) cfg.critical else cfg.accent, 0xff3333ff);
            c.region(ctx.print("widget \"{s}\" ({s})", .{ it.text, @tagName(class) }), wx, 0, w, h, null);
            c.fill(wx, 0, w, h, badge);
            _ = c.text(it.text, wx + badge_pad, text_y, notify_colors.contrast(badge));
        } else {
            _ = c.text(it.text, wx, text_y, fg);
            c.region(ctx.print("widget \"{s}\"", .{it.text}), wx, 0, w, h, null);
        }
        wx += w + gap;
    }

    // The title of the window of the bar (`bar_window`: the maximized
    // window, else the focused one, BR8, BR12), with the colors of its title
    // bar (BR9). A host window without title bar: its tag and its tabs in
    // place of the title, also with one tab (HW12); with panes, the rows of
    // the panes of the top row (HW20).
    const win = bar_window(ctx.sc) orelse return ctx.p2l(h);
    if (cfg.bar_title and end_x > title_start) {
        if (!has_title_bar(win) and hosted(cfg, win)) {
            draw_bar_tabs(ctx, win, title_start, end_x, h);
        } else {
            draw_bar_title(ctx, win, title_start, end_x, h, text_y, pad);
        }
    }
    return ctx.p2l(h);
}

fn tag_occupied(occupied: []const u8, tag: i32) bool {
    var it = mem.tokenizeAny(u8, occupied, " ,\t");
    while (it.next()) |t| {
        const n = std.fmt.parseInt(i32, t, 10) catch continue;
        if (n == tag) return true;
    }
    return false;
}

pub fn focused_window(sc: *const Scene) ?*Window {
    for (sc.windows.items) |w| if (w.focused) return w;
    return null;
}

/// The windows of the scene in the order of the focus, as the focus stack
/// of kwm gives them: the focused window first, then the others from the
/// top of the stack (the last window of the scene) down.
const FocusOrder = struct {
    sc: *const Scene,
    /// The windows of the scene not given yet, from the end.
    left: usize,
    focused_given: bool = false,

    pub fn next(self: *FocusOrder) ?*Window {
        if (!self.focused_given) {
            self.focused_given = true;
            if (focused_window(self.sc)) |w| return w;
        }
        while (self.left > 0) {
            self.left -= 1;
            const w = self.sc.windows.items[self.left];
            if (!w.focused) return w;
        }
        return null;
    }
};

/// context.zig (bar_window_in): the window that the title area of the bar
/// shows (BR8, BR12): the maximized window of the scene (it fills the
/// output), also without the focus, the last focused one of several; else
/// the focused window. Refer to decoration.bar_window.
pub fn bar_window(sc: *const Scene) ?*Window {
    var it: FocusOrder = .{ .sc = sc, .left = sc.windows.items.len };
    return decoration.bar_window(*Window, &it, holds_bar);
}

/// decoration.holds_bar: `maximized` is also fills_output in the
/// playground (refer to `has_title_bar`).
fn holds_bar(win: *Window) bool {
    return decoration.holds_bar(.{ .maximized = win.maximized, .fills_output = false });
}

/// bar.zig (draw_tabs): the rows of the panes of the top row of a host
/// window without title bar in the title area of the bar (HW12, HW20): each
/// over the part of the area above its pane, the band between two rows
/// above the band between the panes (split_tree.bar_rows); a row is the
/// caption of its pane with the tag (the first row that shows) and the tabs, and the last row
/// of the bar is the top edge of the page: the active tab is joined to the
/// window below.
fn draw_bar_tabs(ctx: *Ctx, win: *Window, start: i32, end: i32, h: i32) void {
    const c = ctx.c;
    const focused = ctx.cfg.output_focused;
    const sb = sandbox_of(ctx.cfg, win);
    const map = if (sb != null) ctx.sb else ctx.host;
    var bv = bevel_of(ctx.cfg, map, true);
    bv.outline = 0;
    const unit = ctx.unit();
    c.push_clip(start, 0, end - start, h);
    defer c.pop_clip();

    // The panes of the top row (the one pane of a window without panes),
    // with the spans of their places in physical pixels of the bar (it
    // starts at the left of the output).
    const r = window_rect(ctx, win);
    const lay = window_layout(ctx, win, r, false) catch return;
    var count: usize = 0;
    for (lay.panes) |q| {
        if (q.row == .bar or q.row == .none) count += 1;
    }
    if (count == 0) return;
    const panes = ctx.frame.alloc(Slot, count) catch return;
    const places = ctx.frame.alloc(split_tree.Span, count) catch return;
    var k: usize = 0;
    for (lay.panes) |q| {
        if (q.row != .bar and q.row != .none) continue;
        panes[k] = q;
        places[k] = .{ .x0 = ctx.l2p(q.rect.x), .x1 = ctx.l2p(q.rect.x + q.rect.w) };
        k += 1;
    }
    const rows = ctx.frame.alloc(split_tree.BarRow, count) catch return;
    split_tree.bar_rows(places, rows, start, end);

    const band_top = @max(0, h - unit - ctx.l2p(decoration.caption_height));
    const fp = Scene.focused_pane(win);
    for (panes, rows, 0..) |q, row, i| {
        const span = row.span;
        const width = span.x1 - span.x0;
        if (width <= 0) continue;
        if (row.band) |band| {
            const gap = band.x1 - band.x0;
            c.region("band between the rows", band.x0, 0, gap, h, null);
            for (split_tree.band_fills(.horizontal, gap, h, unit)) |f| {
                c.fill(band.x0 + f.x, f.y, f.w, f.h, switch (f.part) {
                    .face => bv.face,
                    .shadow => bv.shadow,
                    .highlight => bv.highlight,
                });
            }
        }
        const active_row = focused and q.pane == fp;
        const colors = palette.title_colors(map, active_row);
        var col: i32 = 0;
        while (col < width) : (col += 1) c.fill(span.x0 + col, 0, 1, h, decoration.gradient(colors.start, colors.end, col, width));
        c.region(if (count > 1) ctx.print("title (the tabs of pane {d})", .{i}) else "title (the tabs of the window)", span.x0, 0, width, h, .{ .kind = .titlebar, .win = win.id, .pane = q.pane.id });
        c.fill(span.x0, h - unit, width, unit, bv.highlight);
        draw_tabs(ctx, win, q.pane, if (row.tag) tab_tag(ctx, win, sb) else null, active_row, colors, bv, span.x0, span.x1, span.x0, span.x1, .{
            .top = @max(0, band_top - ctx.l2p(tab_bar.selected_rise)),
            .band_top = band_top,
            .edge = h - unit,
            .bottom = h,
        });
    }
}

/// bar.zig: draw_title().
fn draw_bar_title(ctx: *Ctx, win: *Window, start: i32, end: i32, h: i32, text_y: i32, pad: i32) void {
    const c = ctx.c;
    const cfg = ctx.cfg;
    const font = ctx.font;
    const focused = cfg.output_focused;
    const sb = sandbox_of(cfg, win);
    const tab = Scene.active_tab(win);
    const colors = palette.title_colors(if (sb != null) ctx.sb else ctx.host, focused);
    const width = end - start;
    c.push_clip(start, 0, width, h);
    defer c.pop_clip();
    var col: i32 = 0;
    while (col < width) : (col += 1) c.fill(start + col, 0, 1, h, decoration.gradient(colors.start, colors.end, col, width));
    c.region("title", start, 0, width, h, null);
    var x = start;
    if (cfg.title_bar_icon and tab.app != null) {
        const size = ctx.l2p(decoration.icon_size);
        const icon_x = start + @divFloor(pad, 2);
        _ = c.icon(tab.app.?, icon_x, @divFloor(h - size, 2), size, colors.text);
        x = icon_x + size;
    }
    var text_end = end;
    if (sb) |s| {
        const label = label_text(ctx, s);
        const cell_w = font.text_width(label) + pad;
        if (decoration.sandbox_name_x(start, end, cell_w, 0)) |cell_x| {
            const color = sandbox.name_color(s.color, focused, s.warning);
            c.region("title › sandbox name", cell_x, 0, cell_w, h, .{ .kind = .tag, .win = win.id });
            c.fill(cell_x, 0, cell_w, h, color);
            _ = c.text(label, cell_x + @divFloor(pad, 2), text_y, sandbox.text_color(color));
            text_end = @max(start, cell_x - @divFloor(pad, 2));
        }
    }
    c.push_clip(start, 0, text_end - start, h);
    defer c.pop_clip();
    _ = c.text(if (tab.title.len > 0) tab.title else "???", x + @divFloor(pad, 2), text_y, colors.text);
}


// The notifications.

const Fonts = struct {
    regular: *font_zig.Font,
    bold: *font_zig.Font,

    fn pick(self: *const Fonts, style: notify_text.Style) *font_zig.Font {
        return if (style.bold) self.bold else self.regular;
    }

    fn width(context: *const anyopaque, style: notify_text.Style, text: []const u8) u32 {
        const self: *const Fonts = @ptrCast(@alignCast(context));
        return @intCast(@max(0, self.pick(style).text_width(text)));
    }
};

/// notify/view.zig: draw(). Returns the logical height.
fn draw_notification(ctx: *Ctx, n: *const scene_zig.Notification, index: usize, y_logical: i32) !i32 {
    const c = ctx.c;
    const cfg = ctx.cfg;
    const a = ctx.frame;
    const fonts: Fonts = .{ .regular = ctx.font, .bold = ctx.bold };
    const line_h = ctx.font.height();
    const w = ctx.px(notify_constants.width);
    const unit = ctx.px(1);
    const border = notify_frame.width * unit;
    const pad = ctx.px(notify_constants.padding);
    const more = n.more != null;
    const note: ?*const scene_zig.Notification = if (more) null else n;

    // The colors of the GTK theme of the notification: the theme of its
    // sandbox, or of the host (notify_colors.Theme).
    const map = if (note != null and note.?.sandbox) ctx.sb else ctx.host;
    const title = palette.title_colors(map, true);
    const bv = bevel_of(cfg, map, true);
    const theme: notify_colors.Theme = .{
        .face = map.get("active_color_2") orelse notify_constants.fallback_bg,
        .highlight = bv.highlight,
        .shadow = bv.shadow,
        .frame = bv.frame,
        .title = .{ .start = title.start, .end = title.end, .text = title.text, .button_text = title.button_text },
    };
    const accent = Config.color(cfg.accent, 0xf29718ff);
    const critical = Config.color(cfg.critical, 0xff3333ff);
    const colors = if (note) |nt| notify_colors.of(
        switch (nt.urgency) {
            .low => .low,
            .normal => .normal,
            .critical => .critical,
        },
        nt.seen,
        .{ .bg = nt.bg, .fg = nt.fg, .highlight = nt.highlight },
        theme,
        accent,
        critical,
        ctx.blink_on,
    ) else notify_colors.of(.normal, false, .{}, theme, accent, critical, false);
    const pal = colors.window;
    const caption_h = @max(line_h + 2 * ctx.px(notify_constants.caption_padding), notify_frame.min_caption_height(unit));
    const top_h: i32 = if (note != null) caption_h else 0;
    const countdown_h: i32 = if (note != null) notify_constants.countdown_height * unit else 0;

    // The content.
    const has_progress = if (note) |nt| nt.progress != null else false;
    const progress_h: i32 = if (has_progress) ctx.px(notify_constants.progress_height) + pad else 0;
    const icon = if (note) |nt| nt.icon else false;
    const icon_size: i32 = if (icon) ctx.px(notify_constants.icon_size) else 0;
    const text_x = border + pad + (if (icon) icon_size + pad else 0);
    const text_w: u32 = @intCast(@max(1, w - text_x - pad - border));

    var spans: std.ArrayListUnmanaged(notify_text.Span) = .empty;
    if (note) |nt| {
        const actions = nt.actions.len > 0;
        if (!actions and nt.default_action) try spans.append(a, .{ .text = "(A) " });
        if (nt.summary) |s| if (s.len > 0) try spans.append(a, .{ .text = s, .style = .{ .bold = true } });
        const body = mem.trimEnd(u8, nt.body orelse "", " \t\r\n");
        if (body.len > 0) {
            if (nt.summary != null and nt.summary.?.len > 0) try spans.append(a, .{ .text = "\n" });
            var urls: std.ArrayListUnmanaged(notify_text.Url) = .empty;
            try notify_text.parse_markup(a, body, &spans, &urls);
        }
    } else {
        try spans.append(a, .{ .text = ctx.print("({d} more)", .{n.more.?}) });
    }

    // The buttons, in a box at the bottom with the padding above it.
    const button_h = @max(ctx.px(notify_constants.button_height), line_h + ctx.px(8));
    const button_gap = ctx.px(notify_constants.button_gap);
    const buttons_max_w = w - 2 * border - 2 * pad;
    const labels: []const []const u8 = if (note) |nt| nt.actions else &.{};
    const button_widths = try a.alloc(i32, labels.len);
    for (labels, button_widths) |label, *bw| {
        bw.* = @min(notify_buttons.width(ctx.font.text_width(label), ctx.px(notify_constants.button_label_padding), ctx.px(notify_constants.button_min_width)), buttons_max_w);
    }
    const rects = try a.alloc(notify_buttons.Rect, labels.len);
    const buttons_h: i32 = if (labels.len > 0) notify_buttons.layout(button_widths, 0, 0, buttons_max_w, button_h, button_gap, rects) + pad else 0;

    const max_text_h = ctx.px(notify_constants.max_height) - 2 * pad - 2 * border - top_h - progress_h - buttons_h - countdown_h;
    const max_lines: usize = @intCast(@max(1, @divFloor(max_text_h, line_h)));
    const lines = try notify_text.wrap(a, spans.items, text_w, max_lines, .{ .context = &fonts, .width = Fonts.width });
    const text_h: i32 = @as(i32, @intCast(lines.len)) * line_h;

    const content_h = @max(text_h, icon_size);
    const h = @min(ctx.px(notify_constants.max_height), top_h + content_h + progress_h + buttons_h + countdown_h + 2 * pad + 2 * border);
    const h_above_buttons = h - countdown_h - buttons_h;
    const h_without_progress = h_above_buttons - progress_h;

    const x_logical = cfg.output_width - notify_constants.margin_right - notify_constants.width;
    const name = if (more) ctx.print("notification {d} (N more)", .{index}) else ctx.print("notification {d} \"{s}\"", .{ index, n.summary orelse "" });
    c.begin_surface(name, ctx.l2p(x_logical), ctx.l2p(y_logical), w, h, null);
    defer c.end_surface();

    // The frame of a palette window in the 3D edges of the theme, the title
    // row inside it as a title bar (a gradient from the left), and the body.
    const inner_w = w - 2 * border;
    const close = notify_frame.close_rect(w - border, border, caption_h, unit);
    for (notify_frame.fills(w, h, unit)) |f| {
        c.fill(f.rect.x, f.rect.y, f.rect.width, f.rect.height, switch (f.color) {
            .highlight => pal.highlight,
            .face => pal.face,
            .shadow => pal.shadow,
            .frame => pal.frame,
        });
    }
    c.region("frame (bezel)", 0, 0, w, h, null);
    var col: i32 = 0;
    while (top_h > 0 and col < inner_w) : (col += 1) {
        c.fill(border + col, border, 1, top_h, notify_colors.title_at(colors, col, inner_w));
    }
    c.fill(border, border + top_h, inner_w, h - 2 * border - top_h, colors.body);
    c.region("body (window color)", border, border + top_h, inner_w, h - 2 * border - top_h, null);
    if (top_h > 0) c.region("title row", border, border, inner_w, top_h, null);

    // The text and the icon, centered between the title bar and the
    // progress bar.
    const text_y = top_h + @divFloor(h_without_progress - top_h, 2) - @divFloor(text_h, 2);
    if (icon) {
        const icon_y = text_y + @divFloor(text_h, 2) - @divFloor(icon_size, 2);
        c.icon_placeholder(border + pad, icon_y, icon_size, 0x2a5db0ff, true);
    }
    var y = text_y;
    for (lines) |line| {
        var x = text_x;
        for (line.segments) |seg| {
            const f = fonts.pick(seg.style);
            c.font = f;
            const seg_w = c.text(seg.text, x, y, colors.fg);
            c.font = ctx.font;
            const thickness = @max(1, @divFloor(line_h, 14));
            if (seg.style.underline) c.fill(x, y + f.ascent() + thickness, seg_w, thickness, colors.fg);
            if (seg.style.strike) c.fill(x, y + @divFloor(f.ascent() * 2, 3), seg_w, thickness, colors.fg);
            x += seg_w;
        }
        y += line_h;
    }
    c.region("text", text_x, text_y, @intCast(text_w), text_h, null);

    // The progress bar, as wide as the text area with the icon.
    if (note) |nt| if (nt.progress) |progress| {
        const bar_x = border + pad;
        const bar_y = h_without_progress - border;
        const bw = w - 2 * bar_x;
        for (notify_progress.fills(progress, bw, ctx.px(notify_constants.progress_height), ctx.px(1))) |f| {
            c.fill(bar_x + f.rect.x, bar_y + f.rect.y, f.rect.width, f.rect.height, switch (f.color) {
                .highlight => pal.highlight,
                .face => pal.face,
                .shadow => pal.shadow,
                .frame => pal.frame,
                .window => pal.face,
                .progress => colors.highlight,
            });
        }
        c.region(ctx.print("progress bar ({d}%)", .{progress}), bar_x, bar_y, bw, ctx.px(notify_constants.progress_height), null);
    };

    // The buttons, in the bottom right corner.
    if (labels.len > 0) {
        _ = notify_buttons.layout(button_widths, w - border - pad, h - border - countdown_h - pad, buttons_max_w, button_h, button_gap, rects);
        for (rects, labels, 0..) |r, label, i| {
            const id = ctx.print("n{d}a{d}", .{ index, i });
            const down = ctx.ps.is_pressed(id);
            for (notify_buttons.bevel(down, r.width, r.height, unit)) |f| {
                c.fill(r.x + f.rect.x, r.y + f.rect.y, f.rect.width, f.rect.height, switch (f.color) {
                    .highlight => pal.highlight,
                    .face => pal.face,
                    .shadow => pal.shadow,
                    .frame => pal.frame,
                });
            }
            c.region(ctx.print("button \"{s}\"", .{label}), r.x, r.y, r.width, r.height, .{ .kind = .button, .press = id });
            const label_w = ctx.font.text_width(label);
            const shift: i32 = if (down) unit else 0;
            const label_x = r.x + @max(2 * unit, @divFloor(r.width - label_w, 2)) + shift;
            const label_y = r.y + @divFloor(r.height - line_h, 2) + shift;
            _ = c.text(label, label_x, label_y, pal.text);
        }
    }

    const nt = note orelse return ctx.p2l(h);
    // The timeout bar: the time that stays in the text color, from the
    // left.
    const elapsed = if (cfg.animate and nt.timeout > 0) @mod(nt.elapsed + ctx.clock, nt.timeout) else nt.elapsed;
    const left_w = notify_frame.countdown_width(inner_w, elapsed, nt.timeout);
    c.region("timeout bar", border, h - border - countdown_h, left_w, countdown_h, null);
    c.fill(border, h - border - countdown_h, left_w, countdown_h, colors.fg);

    // The close button.
    const close_id = ctx.print("n{d}", .{index});
    const close_down = ctx.ps.is_pressed(close_id);
    for (0..notify_frame.close_height) |by| {
        for (0..notify_frame.close_width) |bx| {
            const color = switch (notify_frame.close_pixel(close_down, bx, by)) {
                .frame => pal.frame,
                .shadow => pal.shadow,
                .face => pal.face,
                .highlight => pal.highlight,
                .glyph => colors.title.button_text,
            };
            c.fill(close.x + @as(i32, @intCast(bx)) * unit, close.y + @as(i32, @intCast(by)) * unit, unit, unit, color);
        }
    }
    c.region("close button", close.x, close.y, close.width, close.height, .{ .kind = .button, .press = close_id });

    // The tag of the sandbox, and the name of the program.
    const title_x = border + ctx.px(notify_constants.caption_title_x);
    var title_end = close.x - notify_frame.close_margin * unit;
    if (nt.sandbox) {
        const sb_color = Config.color(cfg.sandbox_color, 0x808080ff);
        const pad_x = @divFloor(line_h, 2);
        const tag_w = ctx.font.text_width(cfg.sandbox_name) + 2 * pad_x;
        if (notify_frame.tag_x(close.x, tag_w, title_x, unit)) |tag_x| {
            c.region("sandbox tag", tag_x, border, tag_w, caption_h, null);
            c.fill(tag_x, border, tag_w, caption_h, sb_color);
            _ = c.text(cfg.sandbox_name, tag_x + pad_x, border + @divFloor(caption_h - line_h, 2), sandbox.text_color(sb_color));
            title_end = tag_x;
        }
    }
    if (nt.app) |app| if (app.len > 0) {
        c.push_clip(title_x, border, @max(0, title_end - title_x), caption_h);
        defer c.pop_clip();
        c.font = ctx.bold;
        _ = c.text(app, title_x, border + @divFloor(caption_h - line_h, 2), colors.title.text);
        c.font = ctx.font;
        c.region("program name", title_x, border, @max(0, title_end - title_x), caption_h, null);
    };
    return ctx.p2l(h);
}


// The overlay: the dragged tab and its drop, or a tooltip.

fn draw_overlay(ctx: *Ctx) !void {
    const ps = ctx.ps;
    if (ps.pointer == null) return;
    if (ps.drag) |d| if (d.started) {
        if (d.kind == .tab) try draw_tab_drag(ctx);
        return;
    };
    const hover = ps.hover orelse return;
    const lines = try tooltip_lines(ctx, hover) orelse return;
    const win = ctx.sc.window_by_id(hover.win) orelse return;
    draw_tooltip(ctx, lines, if (sandbox_of(ctx.cfg, win) != null) ctx.sb else ctx.host);
}

/// The tooltip of the tag: the sandbox and its windows (kwm: the
/// capabilities and `sandbox ps`), or the text of kwm for the tag "host"
/// (HW7). Of a tab: the whole title, when the tab cuts it.
pub fn tooltip_lines(ctx: *Ctx, h: pointer_zig.Hover) !?[]const []const u8 {
    const win = ctx.sc.window_by_id(h.win) orelse return null;
    switch (h.kind) {
        .tag => {
            const sb = sandbox_of(ctx.cfg, win) orelse {
                if (!hosted(ctx.cfg, win)) return null;
                var lines: std.ArrayListUnmanaged([]const u8) = .empty;
                var it = mem.splitScalar(u8, sandbox.host_tooltip, '\n');
                while (it.next()) |line| try lines.append(ctx.frame, line);
                return lines.items;
            };
            if (sb.info) |info| return info;
            var hosts: usize = 0;
            var tabs: usize = 0;
            var apps: std.StringArrayHashMapUnmanaged(usize) = .empty;
            for (ctx.sc.windows.items) |w| {
                if (!mem.eql(u8, cgroup_of(ctx.cfg, w), sb.name)) continue;
                if (hosted(ctx.cfg, w)) hosts += 1;
                try count_apps(ctx.frame, w.tree, &apps, &tabs);
            }
            var lines: std.ArrayListUnmanaged([]const u8) = .empty;
            try lines.append(ctx.frame, ctx.print("sandbox {s} · bwrap", .{sb.name}));
            try lines.append(ctx.frame, "network · wayland · X · nvidia · clipboard");
            try lines.append(ctx.frame, ctx.print("{d} window{s}, {d} host window{s}", .{ tabs, plural(tabs), hosts, plural(hosts) }));
            var it = apps.iterator();
            while (it.next()) |e| {
                const count = e.value_ptr.*;
                try lines.append(ctx.frame, if (count > 1) ctx.print("  {s} ×{d}", .{ e.key_ptr.*, count }) else ctx.print("  {s}", .{e.key_ptr.*}));
            }
            return lines.items;
        },
        .tab => {
            if (!h.truncated) return null;
            const pane = Scene.find_pane(win.tree, h.pane) orelse return null;
            const i = h.tab orelse return null;
            if (i >= pane.tabs.len()) return null;
            const line = try ctx.frame.alloc([]const u8, 1);
            line[0] = pane.tabs.items.items[i].title;
            return line;
        },
        .close => return null,
    }
}

fn plural(n: usize) []const u8 {
    return if (n == 1) "" else "s";
}

fn count_apps(a: Allocator, node: *const scene_zig.Node, apps: *std.StringArrayHashMapUnmanaged(usize), tabs: *usize) !void {
    switch (node.*) {
        .pane => |p| for (p.tabs.items.items) |t| {
            tabs.* += 1;
            const slot = try apps.getOrPut(a, t.app orelse "?");
            if (!slot.found_existing) slot.value_ptr.* = 0;
            slot.value_ptr.* += 1;
        },
        .split => |s| {
            try count_apps(a, s.left, apps, tabs);
            try count_apps(a, s.right, apps, tabs);
        },
    }
}

/// A tooltip of kwm: tooltip_color and tooltip_text_color of the theme, a
/// frame of 1 px, below the pointer.
fn draw_tooltip(ctx: *Ctx, lines: []const []const u8, map: *const themes_zig.Colors) void {
    const c = ctx.c;
    const font = ctx.font;
    const pointer = ctx.ps.pointer orelse return;
    const p = ctx.unit();
    const pad = ctx.l2p(3);
    const fg = map.get("tooltip_text_color") orelse 0x000000ff;
    var max_w: i32 = 0;
    for (lines) |l| max_w = @max(max_w, font.text_width(l));
    const w = max_w + 2 * (pad + p);
    const h = @as(i32, @intCast(lines.len)) * font.height() + 2 * (pad + p);
    const x = @max(0, @min(pointer.x + ctx.l2p(8), c.width - w));
    const y = @max(0, @min(pointer.y + ctx.l2p(18), c.height - h));
    c.begin_surface("tooltip", x, y, w, h, null);
    defer c.end_surface();
    c.fill(0, 0, w, h, fg);
    c.fill(p, p, w - 2 * p, h - 2 * p, map.get("tooltip_color") orelse 0xffe0a8ff);
    for (lines, 0..) |l, i| _ = c.text(l, pad + p, pad + p + @as(i32, @intCast(i)) * font.height(), fg);
}

/// The dragged tab below the pointer, and where a drop puts it: a mark
/// between the tabs of a row of its cgroup; the part of a pane that the tab
/// takes in a split (the overlay of the surface of Ghostty); elsewhere the
/// frame of the new host window; a red frame on a row or a pane of another
/// cgroup.
fn draw_tab_drag(ctx: *Ctx) !void {
    const c = ctx.c;
    const cfg = ctx.cfg;
    const d = ctx.ps.drag.?;
    const pointer = ctx.ps.pointer.?;
    const win = ctx.sc.window_by_id(d.src.win) orelse return;
    const pane = Scene.find_pane(win.tree, d.src.pane) orelse return;
    if (d.src.tab >= pane.tabs.len()) return;
    const tab = pane.tabs.items.items[d.src.tab];
    const sb = sandbox_of(cfg, win);
    const map = if (sb != null) ctx.sb else ctx.host;
    const bv = bevel_of(cfg, map, true);
    const p = ctx.unit();
    const accent = Config.color(cfg.accent, 0xf29718ff);
    const critical = Config.color(cfg.critical, 0xff3333ff);
    const border = cfg.border_width;

    if (d.target) |t| switch (t) {
        .refused => |r| draw_outline(c, "drop refused: another cgroup", r.rect, p, critical),
        .split => |s| {
            const part = split_tree.drop_part(s.direction, s.rect.w, s.rect.h, split_tree.ratio);
            c.begin_surface(ctx.print("drop: a split, the tab at the {s} of the pane", .{side_name(s.direction)}), s.rect.x + part.x, s.rect.y + part.y, part.w, part.h, null);
            c.fill(0, 0, part.w, part.h, (accent & 0xffffff00) | 0x50);
            c.fill(0, 0, part.w, p, accent);
            c.fill(0, part.h - p, part.w, p, accent);
            c.fill(0, 0, p, part.h, accent);
            c.fill(part.w - p, 0, p, part.h, accent);
            c.end_surface();
        },
        .detach => {
            // Also out of a maximized window: the new host window has the
            // size of before and is not maximized (one maximized window).
            // It has a tab bar with its one tab (HW7).
            const o = detach_origin(ctx, win);
            const th = tab_bar.height;
            draw_outline(c, "drop: a new host window", .{ .x = ctx.l2p(o.x - border), .y = ctx.l2p(o.y - border - th), .w = ctx.l2p(win.w + 2 * border), .h = ctx.l2p(win.h + th + 2 * border) }, p, accent);
        },
        .insert, .stay => {},
    };

    // The tab, in the look of the active tab (with the top edge of the page
    // below it): tab_row.zig draws it alone.
    const pad = ctx.l2p(tab_bar.padding);
    const icon_gap = ctx.l2p(tab_bar.icon_gap);
    const icon_size: i32 = if (cfg.title_bar_icon) ctx.l2p(decoration.icon_size) else 0;
    const grow = ctx.l2p(tab_bar.grow);
    const margin = ctx.l2p(decoration.button_margin);
    const icon: i32 = if (icon_size > 0 and tab.app != null) icon_size + icon_gap else 0;
    const natural = tab_bar.natural_width(ctx.font.text_width(tab.title), icon, pad, tab_bar.close_room(pad, p, ctx.l2p(tab_bar.close_margin)), ctx.l2p(tab_bar.min_width), ctx.l2p(tab_bar.max_width));
    const tab_h = ctx.l2p(tab_bar.caption_height) - (ctx.l2p(tab_bar.tab_top) - ctx.l2p(tab_bar.selected_rise)) + p;
    const surface_w = margin + grow + natural + grow;
    c.begin_surface("the dragged tab", pointer.x - d.grab.x - margin, pointer.y - d.grab.y, surface_w, tab_h, null);
    var layout: tab_row.Layout = .{};
    const one = [_]tab_row.Tab{.{ .title = tab.title, .app_id = tab.app }};
    try tab_row.draw(c, ctx.frame, .{
        .tabs = &one,
        .active = 0,
        .sandbox = null,
        .focused = true,
        .colors = palette.title_colors(map, true),
        .bevel = bv,
        .hover = .none,
        .pressed = false,
        .icons = cfg.title_bar_icon,
        .scale = ctx.scale,
        .x0 = 0,
        .x1 = surface_w,
        .caption_x0 = 0,
        .caption_x1 = surface_w,
        .rows = .{ .top = 0, .band_top = ctx.l2p(tab_bar.selected_rise), .edge = tab_h - p, .bottom = tab_h },
    }, &layout);
    c.end_surface();

    // The mark of the place between the tabs, above the dragged tab.
    if (d.target) |t| if (t == .insert) {
        const tb = c.tabbar_of(t.insert.win, t.insert.pane) orelse return;
        const n = tb.lefts.len;
        if (n == 0) return;
        const ix = if (t.insert.index < n) tb.lefts[t.insert.index] - @divFloor(tb.gap + 1, 2) else tb.rights[n - 1] + @divFloor(tb.gap, 2);
        const mh = tb.band_y1 - tb.band_y0 + 2 * p;
        c.begin_surface("drop: between the tabs", ix - p, tb.band_y0 - p, 2 * p, mh, null);
        c.fill(0, 0, 2 * p, mh, accent);
        c.end_surface();
    };
}

pub fn side_name(direction: split_tree.Direction) []const u8 {
    return switch (direction) {
        .left => "left",
        .right => "right",
        .up => "top",
        .down => "bottom",
        .center => "center",
    };
}

fn draw_outline(c: *Canvas, name: []const u8, r: Rect, p: i32, color: u32) void {
    c.begin_surface(name, r.x, r.y, r.w, r.h, null);
    defer c.end_surface();
    c.fill(0, 0, r.w, p, color);
    c.fill(0, r.h - p, r.w, p, color);
    c.fill(0, 0, p, r.h, color);
    c.fill(r.w - p, 0, p, r.h, color);
}

/// Where the new host window goes when the dragged tab drops here: its
/// title bar stays below the pointer, and the window in the output. Logical
/// pixels.
pub fn detach_origin(ctx: *Ctx, win: *const Window) pointer_zig.Point {
    const cfg = ctx.cfg;
    const d = ctx.ps.drag.?;
    const pointer = ctx.ps.pointer.?;
    const gx = pointer.x - d.grab.x;
    const gy = pointer.y - d.grab.y;
    const border = cfg.border_width;
    const bar = ctx.bar_h;
    // The new window is a host window with one tab: a tab bar.
    const th = tab_bar.height;
    const x = ctx.p2l(gx - ctx.l2p(decoration.button_margin) - ctx.l2p(tab_bar.grow));
    const y = ctx.p2l(gy - (ctx.l2p(tab_bar.tab_top) - ctx.l2p(tab_bar.selected_rise))) + th;
    return .{
        .x = @max(border, @min(x, cfg.output_width - win.w - border)),
        .y = @max(bar + th + border, @min(y, cfg.output_height - win.h - border)),
    };
}


// The keyboard hints (KH): a label on each element that a click can use.

/// An element with a hint of the last frame: its label, and the place of a
/// click on it.
pub const HintItem = struct {
    element: hint_labels.Element,
    label: hint_labels.Label,
};

/// The kind of hint of a region, or null: a region without a click.
fn hint_kind(h: Hit) ?hint_labels.Kind {
    return switch (h.kind) {
        .tab => .tab,
        .close => .title_button,
        .widget => .widget,
        .button => if (h.press) |id| (if (id.len > 0 and id[0] == 'n') .notification else .title_button) else .title_button,
        .window, .client, .titlebar, .tag, .band => null,
    };
}

/// The hints of the screen (KH3 to KH7, KH11), after the frame: the
/// elements of the regions of the canvas whose center no later region of
/// another window covers, their labels, and the boxes of the labels that
/// start with `typed`. Returns the elements with their labels.
pub fn draw_hints(ctx: *Ctx, typed: []const u8) ![]HintItem {
    const c = ctx.c;
    const frame = ctx.frame;
    var items: std.ArrayListUnmanaged(HintItem) = .empty;
    const regions = c.regions.items;
    for (regions, 0..) |r, i| {
        const h = r.hit orelse continue;
        const kind = hint_kind(h) orelse continue;
        const cx = r.rect.x + @divFloor(r.rect.w, 2);
        const cy = r.rect.y + @divFloor(r.rect.h, 2);
        if (cx < 0 or cy < 0 or cx >= c.width or cy >= c.height) continue;
        const covered = for (regions[i + 1 ..]) |above| {
            const ah = above.hit orelse continue;
            if (ah.win != h.win and above.rect.contains(cx, cy)) break true;
        } else false;
        if (covered) continue;
        var e: hint_labels.Element = .{ .kind = kind, .rect = .{ .x = r.rect.x, .y = r.rect.y, .w = r.rect.w, .h = r.rect.h } };
        if (kind == .tab) {
            e.pane = (h.win << 16) | (h.pane & 0xffff);
            e.place = @intCast(h.tab orelse 0);
            const tb = c.tabbar_of(h.win, h.pane);
            e.pane_x = if (tb) |b| b.rect.x else r.rect.x;
            e.pane_y = if (tb) |b| b.rect.y else r.rect.y;
        }
        try items.append(frame, .{ .element = e, .label = .{} });
    }

    const elements = try frame.alloc(hint_labels.Element, items.items.len);
    for (items.items, elements) |it, *e| e.* = it.element;
    const out = try frame.alloc(hint_labels.Label, items.items.len);
    const area: hint_labels.Rect = .{ .x = 0, .y = 0, .w = c.width, .h = c.height };
    try hint_labels.assign(frame, area, elements, out);
    for (items.items, out) |*it, l| it.label = l;

    // The boxes, in the order of priority: tabs first.
    const order = try frame.alloc(usize, items.items.len);
    for (order, 0..) |*o, i| o.* = i;
    std.mem.sort(usize, order, items.items, struct {
        fn less(its: []const HintItem, a: usize, b: usize) bool {
            return @intFromEnum(its[a].element.kind) < @intFromEnum(its[b].element.kind);
        }
    }.less);
    const alphabet: hint_labels.Alphabet = .{};
    const fg = ctx.host.get("tooltip_text_color") orelse 0x000000ff;
    const colors: hint_box.Colors = .{
        .bg = ctx.host.get("tooltip_color") orelse 0xffe0a8ff,
        .fg = fg,
        .typed = hint_box.typed_color(fg),
    };
    const unit = ctx.unit();
    const font = c.font;
    c.font = ctx.bold;
    defer c.font = font;
    var placed: std.ArrayListUnmanaged(hint_labels.Rect) = .empty;
    c.begin_surface("hints", 0, 0, c.width, c.height, null);
    defer c.end_surface();
    for (order) |i| {
        const it = &items.items[i];
        if (it.label.len == 0 or hint_labels.match(alphabet, &it.label, typed) == .no) continue;
        var buf: [hint_labels.max_len]u8 = undefined;
        const text = alphabet.text(&it.label, &buf);
        const s = hint_box.size(c.text_width(text), c.font_height(), unit);
        const box = hint_box.place(it.element, s.w, s.h, unit, area, placed.items);
        try placed.append(frame, box);
        hint_box.draw(c, box, text, typed.len, colors, unit);
    }
    return items.items;
}
