//! The displayed notifications: a layer surface for each one, on the
//! overlay layer, at the top right of its output, below the bar. Refer to
//! doc/dunst.md, sections 7, 8, 10 and 11, and to notify/constants.zig.
//!
//! - A notification gets the output with the focus when it shows first, and
//!   stays there. Each output has its own column of notifications.
//! - The text: the indicators, the summary in bold, the body with its
//!   markup, and the age (notify/text.zig), wrapped to the width.
//! - The colors of a window of the GTK theme of the sandbox of the
//!   notification, or of the host: the body (or the color of a hint of the
//!   client), the frame, the buttons and the progress bar have the window
//!   color of the theme and its 3D edges. A critical notification flashes
//!   as a "blink badge" widget of the bar, with its colors and at the same
//!   time, until the pointer is on it once (notify/colors.zig).
//! - The frame of a palette window (notify/frame.zig), and a title row as
//!   the title bar of a window of the theme: the name of the program, and
//!   the close button at the right end. A notification of a sandbox has a tag before the
//!   close button: the name of the sandbox on its color, as
//!   sandbox_label.zig.
//! - The timeout bar: the last lines inside the frame, in the text color,
//!   as wide as the time that stays.
//! - The timeout of a notification goes slower lower on the screen: at full
//!   speed at the top of the column, at the speed 0 at the bottom of the
//!   output and below it (notify_queue.Speed.at_place). A notification
//!   below the screen does not expire before the user sees it.
//! - With more notifications than the limit, the last row is "(N more)".
//! - A notification with actions other than "default" has a button for each
//!   one, in its bottom right corner, as a dialog (notify/buttons.zig).
//! - The progress bar is a sunken box as a text box, with the progress in
//!   the selection color (notify/progress.zig).
//! - The buttons of the pointer act when they go up: left, on a button its
//!   action, else the action of the notification (`click_choice`), and then
//!   close it; middle, close all; right, close it. While the pointer is on a
//!   notification, it does not expire.
//!
//! Shell surfaces change only in a render sequence: `request_render` asks
//! for one, and `render` makes all changes.

const std = @import("std");
const mem = std.mem;
const log = std.log.scoped(.notify_view);

const wayland = @import("wayland");
const wl = wayland.client.wl;
const wp = wayland.client.wp;
const zwlr = wayland.client.zwlr;
const pixman = @import("pixman");
const fcft = @import("fcft");

const utils = @import("../utils.zig");
const render_ = @import("../render.zig");
const Context = @import("../context.zig");
const Output = @import("../output.zig");
const Bar = @import("../bar.zig");
const theme = @import("../theme.zig");
const sandbox = @import("../sandbox.zig");
const icons = @import("../icons.zig");
const tray_menu = @import("../tray/menu.zig");
const types = @import("../types.zig");
const constants = @import("lib").notify.constants;
const text = @import("lib").notify.text;
const queue_zig = @import("lib").notify.queue;
const notify = @import("../notify.zig");
const buttons = @import("lib").notify.buttons;
const notify_frame = @import("lib").notify.frame;
const progress_bar = @import("lib").notify.progress;
const notify_colors = @import("lib").notify.colors;
const widgets = @import("../widgets.zig");

const ctx = Context.get();

/// The ID of the view of the "(N more)" row.
const more_id = 0;

/// The most buttons of a notification; kwm shows no buttons for more
/// actions.
const max_buttons = 16;
/// The index of the close button of the title bar in `pressed` and
/// `View.button_at`.
const close_index = max_buttons;

const View = struct {
    id: u32,
    output: *Output,
    wl_surface: *wl.Surface,
    layer: *zwlr.LayerSurfaceV1,
    wp_viewport: *wp.Viewport,
    configured: bool = false,
    /// The compositor closed the layer surface: a new view takes its place.
    closed: bool = false,
    buffers: [2]render_.Buffer = .{ .{}, .{} },
    /// The height of the last draw, in logical pixels.
    height: i32 = 0,
    seen: bool = false,
    /// The scale of the last draw.
    scale: u32 = 120,
    /// The buttons of the last draw, in physical pixels, and the index of
    /// the action of each one.
    button_rects: [max_buttons]buttons.Rect = undefined,
    button_actions: [max_buttons]usize = undefined,
    button_len: usize = 0,
    /// The close button of the title bar of the last draw, in physical
    /// pixels.
    close_rect: ?notify_frame.Rect = null,

    /// The button at `x`, `y` in logical pixels, by its index:
    /// `close_index` for the close button.
    fn button_at(self: *const View, x: i32, y: i32) ?usize {
        const px = utils.logical2physics(i32, x, self.scale);
        const py = utils.logical2physics(i32, y, self.scale);
        if (self.close_rect) |r| if (r.contains(px, py)) return close_index;
        for (self.button_rects[0..self.button_len], 0..) |r, i| {
            if (r.contains(px, py)) return i;
        }
        return null;
    }

    fn create(id: u32, output: *Output) !*View {
        const layer_shell = ctx.zwlr_layer_shell orelse return error.NoLayerShell;
        const wl_output = output.wl_output orelse return error.NoOutput;
        const self = try ctx.gpa.create(View);
        errdefer ctx.gpa.destroy(self);
        const wl_surface = try ctx.wl_compositor.createSurface();
        errdefer wl_surface.destroy();
        const wp_viewport = try ctx.wp_viewporter.getViewport(wl_surface);
        errdefer wp_viewport.destroy();
        const layer = try layer_shell.getLayerSurface(wl_surface, wl_output, .overlay, "kwm-notification");
        self.* = .{
            .id = id,
            .output = output,
            .wl_surface = wl_surface,
            .layer = layer,
            .wp_viewport = wp_viewport,
        };
        layer.setListener(*View, layer_listener, self);
        layer.setAnchor(.{ .top = true, .right = true });
        layer.setExclusiveZone(-1);
        layer.setKeyboardInteractivity(.none);
        layer.setSize(constants.width, 1);
        wl_surface.commit();
        return self;
    }

    fn destroy(self: *View) void {
        self.layer.destroy();
        self.wp_viewport.destroy();
        self.wl_surface.destroy();
        self.buffers[0].deinit();
        self.buffers[1].deinit();
        ctx.gpa.destroy(self);
    }

    fn next_buffer(self: *View) ?*render_.Buffer {
        for (&self.buffers) |*buffer| {
            if (!buffer.busy) {
                buffer.occupy();
                return buffer;
            }
        }
        return null;
    }
};


fn layer_listener(layer: *zwlr.LayerSurfaceV1, event: zwlr.LayerSurfaceV1.Event, view: *View) void {
    switch (event) {
        .configure => |data| {
            layer.ackConfigure(data.serial);
            if (!view.configured) {
                view.configured = true;
                request_render();
            }
        },
        // The compositor closed the surface: the next render makes a new
        // view.
        .closed => {
            view.closed = true;
            request_render();
        },
    }
}


var views: std.ArrayList(*View) = .empty;
var dirty = false;
/// The view under the pointer, by ID.
var hovered: ?u32 = null;
/// The button that the left button of the pointer holds down.
var pressed: ?struct { id: u32, index: usize } = null;


pub fn request_render() void {
    dirty = true;
    ctx.manage_dirty(@src());
}


pub fn needs_render() bool {
    return dirty;
}


pub fn deinit() void {
    for (views.items) |v| v.destroy();
    views.clearAndFree(ctx.gpa);
    fonts_deinit();
    countdown_at = null;
}


/// An output goes away: its views go.
pub fn forget(output: *Output) void {
    var i: usize = 0;
    while (i < views.items.len) {
        if (views.items[i].output == output) {
            views.orderedRemove(i).destroy();
        } else i += 1;
    }
    request_render();
}


fn find_view(id: u32) ?*View {
    for (views.items) |v| if (v.id == id) return v;
    return null;
}


fn output_alive(output: *Output) bool {
    var it = ctx.outputs.safeIterator(.forward);
    while (it.next()) |o| if (o == output) return true;
    return false;
}


fn target_output() ?*Output {
    if (ctx.current_output) |o| return o;
    var it = ctx.outputs.safeIterator(.forward);
    return it.next();
}


/// The next change of a countdown line, of the draws of this render.
var countdown_next: ?i64 = null;
/// The time of the pending timer of the countdown lines, or null.
var countdown_at: ?i64 = null;

/// Draw again at the next change of a countdown line.
fn schedule_countdown(t: i64) void {
    const at = countdown_next orelse return;
    // A timer that comes before is enough: its render schedules the next one.
    if (countdown_at) |pending| if (pending <= at and pending >= t) return;
    countdown_at = at;
    ctx.run_later(.fromMilliseconds(@max(0, at - t)), on_countdown);
}

fn on_countdown(_: *Context) void {
    const at = countdown_at orelse return;
    if (notify.now() < at) return;
    countdown_at = null;
    request_render();
}

/// The speed of a timeout changed in this render.
var speed_changed = false;

/// Call in each render sequence.
pub fn render() void {
    if (!dirty) return;
    dirty = false;
    const q = notify.queue();
    const t = notify.now();
    countdown_next = null;
    defer schedule_countdown(t);
    speed_changed = false;
    // The time of the next expiry changes with the speed.
    defer if (speed_changed) notify.reschedule();

    for (views.items) |v| v.seen = false;

    // The next free y of each output, in logical pixels.
    var columns: std.AutoHashMapUnmanaged(*Output, i32) = .empty;
    defer columns.deinit(ctx.gpa);

    for (q.displayed.items) |n| place_view(n.id, n, &columns, t);
    if (blinking()) widgets.start_blinking();
    const hidden = q.hidden();
    if (hidden > 0) place_view(more_id, null, &columns, t);

    // The views of notifications that do not show go away.
    var i: usize = 0;
    while (i < views.items.len) {
        if (!views.items[i].seen) {
            const v = views.orderedRemove(i);
            if (hovered == v.id) hovered = null;
            if (pressed != null and pressed.?.id == v.id) pressed = null;
            v.destroy();
        } else i += 1;
    }
}


fn place_view(id: u32, n: ?*queue_zig.Notification, columns: *std.AutoHashMapUnmanaged(*Output, i32), t: i64) void {
    var view = find_view(id);
    if (view) |v| if (v.closed or !output_alive(v.output)) {
        _ = views.swapRemove(mem.indexOfScalar(*View, views.items, v).?);
        v.destroy();
        view = null;
    };
    if (view == null) {
        const output = target_output() orelse return;
        const v = View.create(id, output) catch |err| {
            log.err("create the surface of notification {} failed: {}", .{ id, err });
            return;
        };
        views.append(ctx.gpa, v) catch {
            v.destroy();
            return;
        };
        view = v;
    }
    const v = view.?;
    v.seen = true;

    const output = v.output;
    const bar = &output.bar;
    const top = top_margin(output);
    const entry = columns.getOrPut(ctx.gpa, output) catch return;
    if (!entry.found_existing) entry.value_ptr.* = top;
    const y = entry.value_ptr.*;

    if (n) |note| {
        const speed = queue_zig.Speed.at_place(y, top, bottom_edge(output));
        if (notify.queue().set_speed(note, speed, t)) speed_changed = true;
    }

    if (v.configured) {
        draw(v, bar, n, y, t) catch |err| log.err("draw notification {} failed: {}", .{ id, err });
    }
    entry.value_ptr.* = y + v.height + constants.gap;
}


/// The space above the first notification: below a bar at the top.
fn top_margin(output: *Output) i32 {
    const bar = &output.bar;
    if (ctx.cfg.bar.position == .top and !bar.hidden) return bar.height(true) + constants.gap;
    return constants.gap;
}


/// The bottom of the column: the bottom of the output, above a bar at the
/// bottom.
fn bottom_edge(output: *Output) i32 {
    const bar = &output.bar;
    if (ctx.cfg.bar.position == .bottom and !bar.hidden) return output.height - bar.height(true);
    return output.height;
}


// The fonts: the bar font, and its bold, italic and bold italic forms.

const FontSet = struct {
    scale: u32,
    bold: render_.Font,
    italic: render_.Font,
    bold_italic: render_.Font,
};

var font_sets: std.ArrayList(FontSet) = .empty;

fn fonts_deinit() void {
    for (font_sets.items) |*f| {
        f.bold.deinit();
        f.italic.deinit();
        f.bold_italic.deinit();
    }
    font_sets.clearAndFree(ctx.gpa);
}

fn font_set(scale: u32) ?*FontSet {
    for (font_sets.items) |*f| if (f.scale == scale) return f;
    var buffer: [512]u8 = undefined;
    const base = ctx.cfg.bar.font;
    var set: FontSet = .{ .scale = scale, .bold = undefined, .italic = undefined, .bold_italic = undefined };
    set.bold.init(std.fmt.bufPrint(&buffer, "{s}:weight=bold", .{ base }) catch return null, scale) catch return null;
    set.italic.init(std.fmt.bufPrint(&buffer, "{s}:slant=italic", .{ base }) catch return null, scale) catch {
        set.bold.deinit();
        return null;
    };
    set.bold_italic.init(std.fmt.bufPrint(&buffer, "{s}:weight=bold:slant=italic", .{ base }) catch return null, scale) catch {
        set.bold.deinit();
        set.italic.deinit();
        return null;
    };
    font_sets.append(ctx.gpa, set) catch return null;
    return &font_sets.items[font_sets.items.len - 1];
}

const Fonts = struct {
    regular: *const render_.Font,
    set: ?*const FontSet,

    fn pick(self: *const Fonts, style: text.Style) *const render_.Font {
        const set = self.set orelse return self.regular;
        if (style.bold and style.italic) return &set.bold_italic;
        if (style.bold) return &set.bold;
        if (style.italic) return &set.italic;
        return self.regular;
    }

    fn width(context: *const anyopaque, style: text.Style, str: []const u8) u32 {
        const self: *const Fonts = @ptrCast(@alignCast(context));
        const utf32 = render_.utils.to_utf8(ctx.gpa, str) catch return 0;
        defer ctx.gpa.free(utf32);
        const run = self.pick(style).rasterize_text_run(utf32) orelse return 0;
        defer run.destroy();
        return render_.utils.text_width(run);
    }
};


// The colors.

const Colors = notify_colors.Colors;

fn colors_of(n: ?*const queue_zig.Notification) Colors {
    const bar_colors = widgets.class_colors();
    const t = theme_colors(if (n) |note| note.sandbox else null);
    const note = n orelse return notify_colors.of(.normal, false, .{}, t, bar_colors.accent, bar_colors.critical, false);
    return notify_colors.of(note.urgency, note.seen, note.colors, t, bar_colors.accent, bar_colors.critical, widgets.blink_phase());
}

/// The colors of the GTK theme of a notification of `sb` (null: of the
/// host).
fn theme_colors(sb: ?queue_zig.Sandbox) notify_colors.Theme {
    const name = notify_colors.theme_of(sb, theme.prefer_dark);
    const title = theme.title_colors_of(name, true);
    const bevel = theme.bevel_of(name, true);
    return .{
        .face = theme.color_of(name, "active_color_2") orelse constants.fallback_bg,
        .highlight = bevel.highlight,
        .shadow = bevel.shadow,
        .frame = bevel.frame,
        .title = .{ .start = title.start, .end = title.end, .text = title.text, .button_text = title.button_text },
    };
}

/// A displayed notification, or the "(N more)" row with the colors of a
/// critical one, flashes: the timer of the flashing of the bar redraws the
/// notifications.
pub fn blinking() bool {
    const q = notify.queue();
    for (q.displayed.items) |n| {
        if (flashes(n)) return true;
    }
    return q.hidden() > 0 and flashes(q.waiting.items[0]);
}

fn flashes(n: *const queue_zig.Notification) bool {
    return n.urgency == .critical and !n.seen;
}

fn fill(buffer: *render_.Buffer, color: u32, x: i32, y: i32, w: i32, h: i32) void {
    if (w <= 0 or h <= 0) return;
    const c = render_.utils.color(color);
    var rect = [_]pixman.Rectangle16{.{ .x = @intCast(x), .y = @intCast(y), .width = @intCast(w), .height = @intCast(h) }};
    _ = pixman.Image.fillRectangles(.src, buffer.image, &c, 1, &rect);
}


/// The spans of the text of `n`: the indicators, the summary in bold, the
/// body, and the age.
fn display_spans(a: mem.Allocator, n: *const queue_zig.Notification, t: i64) ![]text.Span {
    var spans: std.ArrayList(text.Span) = .empty;
    var buffer: [32]u8 = undefined;
    // The buttons show the actions; "(A)" only for the action "default".
    const actions = n.valid and n.actions.len > 0 and queue_zig.button_count(n) == 0;
    const prefix = text.indicators(&buffer, actions, n.urls.len > 0, n.dup_count);
    if (prefix.len > 0) try spans.append(a, .{ .text = try a.dupe(u8, prefix) });
    if (n.summary.len > 0) try spans.append(a, .{ .text = n.summary, .style = .{ .bold = true } });

    // The body, without the white space at its end (dunst g_strchomp).
    var body_end = n.spans.len;
    while (body_end > 0 and mem.trim(u8, n.spans[body_end - 1].text, " \t\r\n").len == 0) body_end -= 1;
    if (body_end > 0) {
        if (n.summary.len > 0) try spans.append(a, .{ .text = "\n" });
        for (n.spans[0..body_end], 0..) |span, k| {
            const s = if (k == body_end - 1) mem.trimEnd(u8, span.text, " \t\r\n") else span.text;
            try spans.append(a, .{ .text = s, .style = span.style });
        }
    }
    const shown_at = n.timestamp - @mod(n.timestamp, 1000);
    const age = text.age(&buffer, t - shown_at, constants.show_age_after);
    if (age.len > 0) try spans.append(a, .{ .text = try a.dupe(u8, age) });
    return spans.items;
}


fn draw(v: *View, bar: *Bar, n: ?*queue_zig.Notification, y_logical: i32, t: i64) !void {
    const scale = bar.scale;
    const px = struct {
        fn of(value: i32, s: u32) i32 {
            return @max(1, utils.logical2physics(i32, value, s));
        }
    }.of;
    var arena: std.heap.ArenaAllocator = .init(ctx.gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const fonts: Fonts = .{ .regular = &bar.font, .set = font_set(scale) };
    const line_h: i32 = bar.font.height();
    const w = px(constants.width, scale);
    const unit = px(1, scale);
    const border = notify_frame.width * unit;
    const pad = px(constants.padding, scale);
    // The "(N more)" row has the colors of the first waiting notification.
    const q = notify.queue();
    const colors = colors_of(n orelse if (q.waiting.items.len > 0) q.waiting.items[0] else null);
    const palette = colors.window;
    // The title row of a palette window inside the frame, and the timeout
    // bar at the bottom. Not for the "(N more)" row.
    const caption_h = @max(line_h + 2 * px(constants.caption_padding, scale), notify_frame.min_caption_height(unit));
    const top_h = if (n != null) caption_h else 0;
    const countdown_h = if (n != null) constants.countdown_height * unit else 0;

    // The content.
    const has_progress = if (n) |note| note.progress != null else false;
    const progress_h = if (has_progress) px(constants.progress_height, scale) + pad else 0;
    const icon = if (n) |note| icon_of(note, px(constants.icon_size, scale)) else null;
    const icon_size = if (icon != null) px(constants.icon_size, scale) else 0;
    const text_x = border + pad + (if (icon != null) icon_size + pad else 0);
    const text_w: u32 = @intCast(@max(1, w - text_x - pad - border));

    const spans: []const text.Span = if (n) |note| try display_spans(a, note, t) else blk: {
        var buf: [32]u8 = undefined;
        const more = try std.fmt.bufPrint(&buf, "({} more)", .{ q.hidden() });
        const s = try a.alloc(text.Span, 1);
        s[0] = .{ .text = try a.dupe(u8, more) };
        break :blk s;
    };
    // The buttons, in a box at the bottom with the padding above it.
    v.scale = scale;
    v.button_len = 0;
    var button_widths: [max_buttons]i32 = undefined;
    const button_h = @max(px(constants.button_height, scale), line_h + px(8, scale));
    const button_gap = px(constants.button_gap, scale);
    const buttons_max_w = w - 2 * border - 2 * pad;
    if (n) |note| if (queue_zig.button_count(note) <= max_buttons) {
        for (note.actions, 0..) |action, i| {
            if (!note.valid or !buttons.has_button(action.key)) continue;
            const run = bar.font.rasterize_text_run(try render_.utils.to_utf8(a, label_of(action))) orelse continue;
            defer run.destroy();
            const label_w: i32 = @intCast(render_.utils.text_width(run));
            const bw = buttons.width(label_w, px(constants.button_label_padding, scale), px(constants.button_min_width, scale));
            button_widths[v.button_len] = @min(bw, buttons_max_w);
            v.button_actions[v.button_len] = i;
            v.button_len += 1;
        }
    };
    // The rows of the buttons, from a box at 0, 0: the layout again after
    // the height is known.
    const buttons_h = if (v.button_len > 0)
        buttons.layout(button_widths[0..v.button_len], 0, 0, buttons_max_w, button_h, button_gap, &v.button_rects) + pad
    else 0;

    const max_text_h = px(constants.max_height, scale) - 2 * pad - 2 * border - top_h - progress_h - buttons_h - countdown_h;
    const max_lines: usize = @intCast(@max(1, @divFloor(max_text_h, line_h)));
    const lines = try text.wrap(a, spans, text_w, max_lines, .{ .context = &fonts, .width = Fonts.width });
    const text_h: i32 = @as(i32, @intCast(lines.len)) * line_h;

    const content_h = @max(text_h, icon_size);
    const h = @min(px(constants.max_height, scale), top_h + content_h + progress_h + buttons_h + countdown_h + 2 * pad + 2 * border);
    const h_above_buttons = h - countdown_h - buttons_h;
    const h_without_progress = h_above_buttons - progress_h;

    const buffer = v.next_buffer() orelse return error.NoBuffer;
    buffer.init(w, h) catch |err| {
        buffer.busy = false;
        return err;
    };

    // The frame of a palette window in the 3D edges of the theme, the title
    // row inside it as a title bar (a gradient from the left), and the
    // body.
    const inner_w = w - 2 * border;
    const close = notify_frame.close_rect(w - border, border, caption_h, unit);
    for (notify_frame.fills(w, h, unit)) |f| {
        const color = switch (f.color) {
            .highlight => palette.highlight,
            .face => palette.face,
            .shadow => palette.shadow,
            .frame => palette.frame,
        };
        fill(buffer, color, f.rect.x, f.rect.y, f.rect.width, f.rect.height);
    }
    var col: i32 = 0;
    while (top_h > 0 and col < inner_w) : (col += 1) {
        fill(buffer, notify_colors.title_at(colors, col, inner_w), border + col, border, 1, top_h);
    }
    fill(buffer, colors.body, border, border + top_h, inner_w, h - 2 * border - top_h);

    // The text and the icon, centered between the title bar and the
    // progress bar.
    const text_y = top_h + @divFloor(h_without_progress - top_h, 2) - @divFloor(text_h, 2);
    if (icon) |image| {
        const icon_y = text_y + @divFloor(text_h, 2) - @divFloor(icon_size, 2);
        Bar.draw_image(buffer, image, border + pad, icon_y, icon_size);
        if (n != null and n.?.image != null) _ = image.unref();
    }
    const fg = render_.utils.color(colors.fg);
    var y = text_y;
    for (lines) |line| {
        var x = text_x;
        for (line.segments) |seg| {
            const font = fonts.pick(seg.style);
            const utf32 = try render_.utils.to_utf8(a, seg.text);
            const run = font.rasterize_text_run(utf32) orelse continue;
            defer run.destroy();
            const seg_w: i32 = @intCast(render_.utils.text_width(run));
            _ = font.render_text(buffer, run, &fg, x, y);
            const thickness = @max(1, @divFloor(line_h, 14));
            if (seg.style.underline) fill(buffer, colors.fg, x, y + font.font.ascent + thickness, seg_w, thickness);
            if (seg.style.strike) fill(buffer, colors.fg, x, y + @divFloor(font.font.ascent * 2, 3), seg_w, thickness);
            x += seg_w;
        }
        y += line_h;
    }

    // The progress bar, as wide as the text area with the icon.
    if (n) |note| if (note.progress) |progress| {
        const bar_x = border + pad;
        const bar_y = h_without_progress - border;
        for (progress_bar.fills(progress, w - 2 * bar_x, px(constants.progress_height, scale), px(1, scale))) |f| {
            const color = switch (f.color) {
                .highlight => palette.highlight,
                .face => palette.face,
                .shadow => palette.shadow,
                .frame => palette.frame,
                .window => palette.face,
                .progress => colors.highlight,
            };
            fill(buffer, color, bar_x + f.rect.x, bar_y + f.rect.y, f.rect.width, f.rect.height);
        }
    };

    // The buttons, in the bottom right corner.
    if (v.button_len > 0) {
        _ = buttons.layout(button_widths[0..v.button_len], w - border - pad, h - border - countdown_h - pad, buttons_max_w, button_h, button_gap, &v.button_rects);
        const note = n.?;
        const label_fg = render_.utils.color(palette.text);
        for (v.button_rects[0..v.button_len], v.button_actions[0..v.button_len], 0..) |r, action, i| {
            const down = if (pressed) |p| p.id == note.id and p.index == i else false;
            for (buttons.bevel(down, r.width, r.height, unit)) |f| {
                const color = switch (f.color) {
                    .highlight => palette.highlight,
                    .face => palette.face,
                    .shadow => palette.shadow,
                    .frame => palette.frame,
                };
                fill(buffer, color, r.x + f.rect.x, r.y + f.rect.y, f.rect.width, f.rect.height);
            }
            const run = bar.font.rasterize_text_run(try render_.utils.to_utf8(a, label_of(note.actions[action]))) orelse continue;
            defer run.destroy();
            const label_w: i32 = @intCast(render_.utils.text_width(run));
            const shift: i32 = if (down) unit else 0;
            const label_x = r.x + @max(2 * unit, @divFloor(r.width - label_w, 2)) + shift;
            const label_y = r.y + @divFloor(r.height - line_h, 2) + shift;
            _ = bar.font.render_text(buffer, run, &label_fg, label_x, label_y);
        }
    }

    // The title row: the name of the program at the left in bold, the
    // close button at the right end, and the tag of the sandbox before it.
    v.close_rect = null;
    if (n) |note| {
        // The timeout bar: the time that stays in the text color, from the
        // left. It halts while the pointer is on a notification.
        const elapsed = q.elapsed(note, t);
        const left_w = notify_frame.countdown_width(inner_w, elapsed, note.timeout);
        fill(buffer, colors.fg, border, h - border - countdown_h, left_w, countdown_h);
        if (notify_frame.countdown_next(inner_w, elapsed, note.timeout, constants.countdown_min_step)) |next| {
            if (q.time_of(note, next)) |at| countdown_next = if (countdown_next) |c| @min(c, at) else at;
        }

        v.close_rect = close;
        const close_down = if (pressed) |p| p.id == note.id and p.index == close_index else false;
        for (0..notify_frame.close_height) |by| {
            for (0..notify_frame.close_width) |bx| {
                const color = switch (notify_frame.close_pixel(close_down, bx, by)) {
                    .frame => palette.frame,
                    .shadow => palette.shadow,
                    .face => palette.face,
                    .highlight => palette.highlight,
                    .glyph => colors.title.button_text,
                };
                fill(buffer, color, close.x + @as(i32, @intCast(bx)) * unit, close.y + @as(i32, @intCast(by)) * unit, unit, unit);
            }
        }
        const title_x = border + px(constants.caption_title_x, scale);
        var title_end = close.x - notify_frame.close_margin * unit;
        if (note.sandbox) |sb| draw_tag: {
            const run = bar.font.rasterize_text_run(try render_.utils.to_utf8(a, sb.name)) orelse break :draw_tag;
            defer run.destroy();
            const pad_x: i32 = @divFloor(line_h, 2);
            const tag_w: i32 = @as(i32, @intCast(render_.utils.text_width(run))) + 2 * pad_x;
            const tag_x = notify_frame.tag_x(close.x, tag_w, title_x, unit) orelse break :draw_tag;
            fill(buffer, sb.color, tag_x, border, tag_w, caption_h);
            const tag_fg = render_.utils.color(sandbox.text_color(sb.color));
            _ = bar.font.render_text(buffer, run, &tag_fg, tag_x + pad_x, border + @divFloor(caption_h - line_h, 2));
            title_end = tag_x;
        }
        const title = app_title(note);
        if (title.len > 0) draw_title: {
            const font = fonts.pick(.{ .bold = true });
            const run = font.rasterize_text_run(try render_.utils.to_utf8(a, title)) orelse break :draw_title;
            defer run.destroy();
            // A long name stops before the tag and the close button.
            var clip: pixman.Region16 = undefined;
            clip.initRect(@intCast(title_x), @intCast(border), @intCast(@max(0, title_end - title_x)), @intCast(caption_h));
            defer clip.deinit();
            _ = buffer.image.setClipRegion(&clip);
            defer {
                var all: pixman.Region16 = undefined;
                all.initRect(0, 0, @intCast(w), @intCast(h));
                _ = buffer.image.setClipRegion(&all);
                all.deinit();
            }
            // The text color of the title bar of the theme.
            const caption_fg = render_.utils.color(colors.title.text);
            _ = font.render_text(buffer, run, &caption_fg, title_x, border + @divFloor(caption_h - line_h, 2));
        }
    }

    const logical_w = utils.physics2logical(i32, w, scale);
    const logical_h = utils.physics2logical(i32, h, scale);
    v.height = logical_h;
    v.layer.setSize(@intCast(logical_w), @intCast(logical_h));
    v.layer.setMargin(y_logical, constants.margin_right, 0, 0);
    v.wl_surface.attach(buffer.wl_buffer, 0, 0);
    v.wl_surface.damageBuffer(0, 0, w, h);
    v.wp_viewport.setDestination(logical_w, logical_h);
    v.wl_surface.commit();
}


/// The name of the program in the title bar: "" when the client gave none.
fn app_title(n: *const queue_zig.Notification) []const u8 {
    return if (mem.eql(u8, n.app_name, queue_zig.unknown_app)) "" else n.app_name;
}


/// The label of the button of `action`: its key when the label is empty.
fn label_of(action: queue_zig.Action) []const u8 {
    return if (action.label.len > 0) action.label else action.key;
}


/// The icon of `n` for a square of `size` physical pixels: the raw image,
/// else the icon name or path. The caller unrefs a raw image.
fn icon_of(n: *const queue_zig.Notification, size: i32) ?*pixman.Image {
    if (n.image) |img| return image_of(img);
    if (n.icon.len == 0) return null;
    var name = n.icon;
    var path_buffer: [4096]u8 = undefined;
    if (mem.startsWith(u8, name, "file://")) {
        name = uri_path(name["file://".len..], &path_buffer) orelse return null;
    } else if (!mem.startsWith(u8, name, "/")) {
        for (constants.icon_aliases) |alias| if (mem.eql(u8, alias[0], name)) {
            name = alias[1];
        };
    }
    const found = icons.app(name, size, 0xffffffff) orelse return null;
    return found.image;
}


/// A file:// path without its percent encoding.
fn uri_path(encoded: []const u8, buffer: []u8) ?[]const u8 {
    var len: usize = 0;
    var i: usize = 0;
    while (i < encoded.len) : (i += 1) {
        if (len >= buffer.len) return null;
        if (encoded[i] == '%' and i + 2 < encoded.len) {
            buffer[len] = std.fmt.parseInt(u8, encoded[i + 1 .. i + 3], 16) catch return null;
            i += 2;
        } else buffer[len] = encoded[i];
        len += 1;
    }
    return buffer[0..len];
}


/// A pixman image of the raw image of a hint (RGB or RGBA, 8 bits),
/// premultiplied.
fn image_of(img: queue_zig.Image) ?*pixman.Image {
    const image = pixman.Image.createBits(.a8r8g8b8, img.width, img.height, null, 0) orelse return null;
    const data = image.getData() orelse return image;
    const stride: usize = @intCast(@divExact(image.getStride(), 4));
    const channels: usize = @intCast(img.channels);
    for (0..@intCast(img.height)) |row| {
        for (0..@intCast(img.width)) |col| {
            const p = img.data[row * @as(usize, @intCast(img.rowstride)) + col * channels ..];
            const alpha: u32 = if (img.has_alpha) p[3] else 255;
            const r: u32 = @as(u32, p[0]) * alpha / 255;
            const g: u32 = @as(u32, p[1]) * alpha / 255;
            const b: u32 = @as(u32, p[2]) * alpha / 255;
            data[row * stride + col] = alpha << 24 | r << 16 | g << 8 | b;
        }
    }
    return image;
}


// The pointer.

/// The notification of the surface `wl_surface`, or null.
fn id_at(wl_surface: *wl.Surface) ?u32 {
    for (views.items) |v| if (v.wl_surface == wl_surface) return v.id;
    return null;
}


pub fn is_surface(wl_surface: *wl.Surface) bool {
    return id_at(wl_surface) != null;
}


/// The pointer is on `wl_surface`, or on no surface of kwm (null).
pub fn pointer(wl_surface: ?*wl.Surface) void {
    const id: ?u32 = if (wl_surface) |s| id_at(s) else null;
    const on: ?u32 = if (id) |i| if (i == more_id) null else i else null;
    if (on == hovered) return;
    hovered = on;
    if (pressed != null) {
        pressed = null;
        request_render();
    }
    notify.queue().hover(on, notify.now());
    // A critical notification stops to flash: draw it in its new colors.
    // The countdown lines halt, and continue when the pointer leaves.
    request_render();
    notify.changed();
}


/// A button on `wl_surface` at `x`, `y` (logical pixels). True when it is
/// the surface of a notification. The buttons act when they go up (dunst
/// input_handle_click); a button of an action acts only when the left button
/// goes down and up on it.
pub fn pointer_button(wl_surface: *wl.Surface, x: i32, y: i32, button: types.Button, pressed_now: bool) bool {
    const id = id_at(wl_surface) orelse return false;
    if (id == more_id) return true;
    const v = find_view(id).?;
    const on_button = v.button_at(x, y);
    if (button == .left and pressed_now) {
        if (on_button) |index| {
            pressed = .{ .id = id, .index = index };
            request_render();
        }
        return true;
    }
    if (pressed_now) return true;

    const held = pressed;
    if (button == .left and held != null) {
        pressed = null;
        request_render();
    }
    const q = notify.queue();
    switch (button) {
        .left => {
            const n = q.find(id) orelse return true;
            if (held) |p| {
                // Released away from the button that went down: nothing.
                if (p.id != id or on_button != p.index) return true;
                // The close button closes without an action.
                if (p.index != close_index) notify.button_chosen(id, v.button_actions[p.index]);
                q.mark_closing(id, .dismissed);
            } else if (on_button != null) {
                return true;
            } else {
                const c = queue_zig.click_choice(n);
                // The menu closes the notification after a choice.
                if (c == .menu) {
                    open_menu_closing(n, true);
                } else {
                    _ = notify.do_choice(n, c);
                    q.mark_closing(id, .dismissed);
                }
            }
        },
        .middle => q.close_all(),
        .right => q.mark_closing(id, .dismissed),
        else => {},
    }
    notify.changed();
    return true;
}


// The menu of the actions and of the URLs.

var menu_closes = false;

pub fn open_menu(n: *queue_zig.Notification) void {
    open_menu_closing(n, false);
}

fn open_menu_closing(n: *queue_zig.Notification, closes: bool) void {
    var arena: std.heap.ArenaAllocator = .init(ctx.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const count = queue_zig.menu_len(n);
    const rows = a.alloc([]const u8, count) catch return;
    for (rows, 0..) |*row, i| {
        row.* = switch (queue_zig.menu_row(n, i).?) {
            .action => |action| action.label,
            .url => |u| if (u.label.len > 0)
                std.fmt.allocPrint(a, "[{s}] {s}", .{ u.label, u.url }) catch u.url
            else u.url,
        };
    }
    menu_closes = closes;
    const view = find_view(n.id);
    const output = if (view) |v| v.output else target_output();
    const place: tray_menu.Place = if (output) |o| .{
        .x = o.width - constants.margin_right - constants.width,
        .y = top_margin(o),
        .right = constants.margin_right,
    } else .{ .x = 0, .y = 0, .right = 0 };
    tray_menu.choose(n.summary, rows, place, .{ .callback = menu_done, .cookie = n.id });
}

fn menu_done(id: u32, row: ?usize) void {
    if (row) |r| {
        notify.menu_chosen(id, r);
        // dunst closes the notification only after a choice.
        if (menu_closes) notify.queue().mark_closing(id, .dismissed);
    }
    notify.changed();
}
