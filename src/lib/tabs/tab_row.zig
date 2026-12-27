//! The drawing of the tab bar of a host window: the tag of the sandbox, the
//! tabs, and the close button of the active tab. title_bar.zig draws it in
//! the title bar of the active tab, and bar.zig in the bar for a host window
//! without title bar; the playground (src/playground/) draws it in a
//! browser. tab_bar.zig gives the places and the pixels; this file puts them
//! on a canvas, and keeps the places for the pointer. Refer to host.zig for
//! the host windows.
//!
//! The canvas is `anytype`: pixman_canvas.zig in kwm (a buffer with pixman
//! and fcft), and canvas.zig of the playground. It has the functions:
//!
//!     fill(x, y, w, h, rgba) void       a rectangle in a color 0xRRGGBBAA
//!     text(str, x, y, rgba) i32         a text with its top at y; its width
//!     text_width(str) i32
//!     font_height() i32
//!     icon(app_id, x, y, size, rgba) bool   the icon of a program; false: none
//!     push_clip(x, y, w, h) void        the next draws stay in the rectangle
//!     pop_clip() void
//!
//! The coordinates are physical pixels of the canvas. The rows of the state
//! (tab_bar.Rows) give the places: with `side = .bottom` the bar hangs below
//! the page, upside down (the playground, for the row of a pane at its
//! bottom). This file has no Wayland objects: `zig build test` runs its tests
//! with a canvas of characters, and the wasm of the playground has it.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const log = std.log.scoped(.tab_row);

const decoration = @import("../decoration.zig");
const tab_bar = @import("tab_bar.zig");
const sandbox = @import("../sandbox.zig");
const palette = @import("../theme/palette.zig");
const spinner = @import("../decoration/spinner.zig");


/// What the pointer is on.
pub const Hover = union(enum) {
    none,
    tag,
    tab: usize,
    /// The close button of the active tab.
    close,
};


/// The sandbox of the tag. Refer to title_bar.zig.
pub const Sandbox = struct {
    name: []const u8,
    color: u32,
    warning: bool = false,
    /// The window runs on the host (HW1): the tag reads `name` ("host") on
    /// a neutral color of the theme, the shadow of the bevel of the row,
    /// not on `color` (HW7). Refer to `tag_color`.
    host: bool = false,
};


/// The color of the tag of `s` on a row with `bevel`: the color of the
/// sandbox, or the shadow of the bevel for the host, a gray of the theme
/// that no sandbox has; dim when the row does not have the focus, never
/// for a warning (sandbox.name_color).
pub fn tag_color(s: Sandbox, bevel: palette.Bevel, focused: bool) u32 {
    const color = if (s.host) bevel.shadow else s.color;
    return sandbox.name_color(color, focused, s.warning);
}


/// A tab: the values of its window.
pub const Tab = struct {
    title: []const u8,
    /// The app_id of the window, for its icon. null: no icon.
    app_id: ?[]const u8 = null,
    /// The window is busy: the spinner in place of the icon (AC8).
    busy: bool = false,
    /// The window has activity: the tab blinks (AC9).
    activity: bool = false,
};


/// The values of a tab bar.
pub const State = struct {
    tabs: []const Tab,
    active: usize,
    sandbox: ?Sandbox,
    focused: bool,
    colors: palette.TitleColors,
    bevel: palette.Bevel,
    hover: Hover,
    /// The pointer button is down on the close button of the active tab.
    pressed: bool,
    /// The tabs show the icons of their programs (`title_bar_icon`).
    icons: bool,
    /// The scale of the output, in 120ths.
    scale: u32,
    /// The left end and the right end of the tab bar in the canvas, in
    /// physical pixels.
    x0: i32,
    x1: i32,
    /// The left end and the right end of the caption of the row in the
    /// canvas: its gradient goes from `colors.start` at `caption_x0` to
    /// `colors.end` at the column before `caption_x1`. The caption behind a
    /// tab gives the dim face of an inactive tab (`inactive_face`). A title
    /// bar has the caption over its whole width and the tab bar ends (`x1`)
    /// before its right margin; in the bar the two spans are the same.
    caption_x0: i32,
    caption_x1: i32,
    rows: tab_bar.Rows,
    /// The bright ball of the spinners of the busy tabs (AC8).
    spinner_frame: usize = 0,
    /// The phase of the blink of the tabs with activity that shows the
    /// other look (AC9).
    blink_on: bool = false,
};


/// The places of the last draw, in physical pixels of the canvas, for the
/// pointer.
pub const Layout = struct {
    places: std.ArrayListUnmanaged(tab_bar.Place) = .empty,
    /// For each tab, true when its label is cut with an ellipsis.
    cut: std.ArrayListUnmanaged(bool) = .empty,
    rows: tab_bar.Rows = .{ .top = 0, .band_top = 0, .edge = 0, .bottom = 0 },
    grow: i32 = 0,
    gap: i32 = 0,
    active: usize = 0,
    tag: ?decoration.Rect = null,
    close: ?decoration.Rect = null,

    pub fn deinit(self: *Layout, gpa: mem.Allocator) void {
        self.places.deinit(gpa);
        self.cut.deinit(gpa);
    }

    /// The tab at (`x`, `y`) of the canvas. null: no tab there.
    pub fn tab_at(self: *const Layout, x: i32, y: i32) ?usize {
        const index = tab_bar.tab_at(self.places.items, self.active, self.grow, x) orelse return null;
        const rect = tab_bar.tab_rect(self.places.items[index], index == self.active, self.grow, self.rows);
        return if (rect.contains(x, y)) index else null;
    }

    /// What the pointer at (`x`, `y`) of the canvas is on.
    pub fn hover_at(self: *const Layout, x: i32, y: i32) Hover {
        if (self.close) |r| if (r.contains(x, y)) return .close;
        if (self.tag) |r| if (r.contains(x, y)) return .tag;
        if (self.tab_at(x, y)) |i| return .{ .tab = i };
        return .none;
    }

    /// The gap of a drop at `x` of the canvas. Refer to tab_bar.drop_index.
    pub fn drop_index(self: *const Layout, x: i32) usize {
        return tab_bar.drop_index(self.places.items, x);
    }

    /// The mark of a drop at the gap `index`: a line of 2 logical pixels
    /// between the tabs, from one unit above the active tab to the bottom
    /// (on the bottom side, from the page edge to one unit below the active
    /// tab), in physical pixels of the canvas. null: no tabs.
    pub fn drop_mark(self: *const Layout, index: usize, unit: i32) ?decoration.Rect {
        if (self.places.items.len == 0) return null;
        const x = tab_bar.drop_mark_x(self.places.items, index, self.gap);
        return self.rows.at_side(.{ .x = x - unit, .y = self.rows.top - unit, .width = 2 * unit, .height = self.rows.bottom - self.rows.top + unit });
    }
};


/// The part of a tab in the colors of the bevel.
fn part_color(part: tab_bar.Part, face: u32, bevel: palette.Bevel) u32 {
    return switch (part) {
        .face => face,
        .highlight => bevel.highlight,
        .shadow => bevel.shadow,
        .frame => bevel.frame,
    };
}


/// The bevel of an inactive tab at `place`: each color of the bevel of
/// the theme, dim over the caption behind the tab (the color of the
/// gradient of the row at the center of the tab; `tab_bar.dimmed`), so the
/// face and the edges blend with the caption. The active tab has the plain
/// bevel.
pub fn inactive_bevel(state: State, place: tab_bar.Place) palette.Bevel {
    const center = place.x + @divFloor(place.width, 2);
    const behind = decoration.gradient(state.colors.start, state.colors.end, center - state.caption_x0, state.caption_x1 - state.caption_x0);
    var bevel = state.bevel;
    inline for (.{ "face", "highlight", "shadow", "frame" }) |name| {
        @field(bevel, name) = tab_bar.dimmed(@field(state.bevel, name), behind, tab_bar.dim_opacity_percent, tab_bar.dim_desaturate_percent);
    }
    return bevel;
}


/// The face of an inactive tab at `place` (`inactive_bevel`).
pub fn inactive_face(state: State, place: tab_bar.Place) u32 {
    return inactive_bevel(state, place).face;
}


/// The width of a text on the canvas, for tab_bar.fit.
fn Measure(comptime Canvas: type) type {
    return struct {
        canvas: Canvas,

        /// The width of `text`, with an ellipsis after it when `ellipsis`.
        fn width(self: @This(), text: []const u8, ellipsis: bool) i32 {
            var buf: [4096]u8 = undefined;
            const s = if (!ellipsis) text else std.fmt.bufPrint(&buf, "{s}…", .{text}) catch text;
            return self.canvas.text_width(s);
        }
    };
}


inline fn l2p(v: i32, scale: u32) i32 {
    return @intCast(@divFloor(v * @as(i32, @intCast(scale)), 120));
}


/// Draw the tab bar of `state` on `canvas`, with memory of `gpa` for the
/// places, and keep its places in `layout`. The caller fills the background
/// (the caption) and the top edge of the page.
pub fn draw(canvas: anytype, gpa: mem.Allocator, state: State, layout: *Layout) !void {
    const scale = state.scale;
    const unit: i32 = @intCast(@max(1, scale / 120));
    const rows = state.rows;

    layout.places.clearRetainingCapacity();
    layout.cut.clearRetainingCapacity();
    layout.rows = rows;
    layout.grow = l2p(tab_bar.grow, scale);
    layout.gap = l2p(tab_bar.gap, scale);
    layout.active = state.active;
    layout.tag = null;
    layout.close = null;

    // The clip: the tab bar between x0 and x1, all the rows of the canvas
    // down to the bottom of the active tab (the tag is centered on the
    // caption, above the top of the tabs).
    canvas.push_clip(state.x0, 0, @max(0, state.x1 - state.x0), rows.bottom);
    defer canvas.pop_clip();

    // The tag of the sandbox, or of the host, with the same margin on its
    // four sides.
    var x = state.x0;
    if (state.sandbox) |s| {
        var bg = tag_color(s, state.bevel, state.focused);
        if (state.hover == .tag) bg = tab_bar.lighter(bg, tab_bar.hover_percent);
        const text_w = canvas.text_width(s.name);
        const pad = @divFloor(canvas.font_height(), 3);
        const m = l2p(tab_bar.tag_margin, scale);
        const rect = rows.at_side(tab_bar.tag_rect(x + m, rows.edge, m, text_w, pad, canvas.font_height()));
        canvas.fill(rect.x, rect.y, rect.width, rect.height, bg);
        _ = canvas.text(s.name, rect.x + pad, rect.y + @divFloor(rect.height - canvas.font_height(), 2), sandbox.text_color(bg));
        layout.tag = rect;
        log.debug("tag ({s}) at {}-{}", .{ s.name, rect.x, rect.x + rect.width });
        x = rect.x + rect.width + m;
    } else {
        x += l2p(decoration.button_margin, scale);
    }

    // The places of the tabs.
    const n = state.tabs.len;
    if (n == 0) return;
    const pad = l2p(tab_bar.padding, scale);
    const icon_size: i32 = if (state.icons) l2p(decoration.icon_size, scale) else 0;
    const icon_gap = l2p(tab_bar.icon_gap, scale);
    const close = tab_bar.close_room(pad, unit, l2p(tab_bar.close_margin, scale));
    const measure: Measure(@TypeOf(canvas)) = .{ .canvas = canvas };

    const naturals = try gpa.alloc(i32, n);
    defer gpa.free(naturals);
    const widths = try gpa.alloc(i32, n);
    defer gpa.free(widths);
    for (state.tabs, naturals) |tab, *natural| {
        const icon: i32 = if (tab.busy) l2p(decoration.icon_size, scale) + icon_gap else if (icon_size > 0 and tab.app_id != null) icon_size + icon_gap else 0;
        natural.* = tab_bar.natural_width(
            measure.width(tab.title, false),
            icon, pad, close, l2p(tab_bar.min_width, scale), l2p(tab_bar.max_width, scale),
        );
    }
    tab_bar.fit_widths(naturals, widths, tab_bar.tabs_room(x, state.x1, layout.grow), layout.gap, l2p(tab_bar.min_width, scale));
    try layout.places.resize(gpa, n);
    try layout.cut.resize(gpa, n);
    @memset(layout.cut.items, false);
    tab_bar.place_tabs(widths, layout.places.items, x, layout.gap, layout.grow);
    for (layout.places.items, state.tabs, 0..) |place, tab, i| {
        log.debug("tab {} ({s}) at {}-{}{s}", .{
            i, tab.app_id orelse "", place.x, place.x + place.width,
            if (i == layout.active) " active" else "",
        });
    }

    // The inactive tabs, then the active one above them.
    const active = layout.active;
    for (0..n) |i| {
        if (i != active) draw_tab(canvas, state, layout, i, pad, icon_size, icon_gap, close, measure);
    }
    if (active < n) draw_tab(canvas, state, layout, active, pad, icon_size, icon_gap, close, measure);
}


fn draw_tab(
    canvas: anytype,
    state: State,
    layout: *Layout,
    index: usize,
    pad: i32,
    icon_size: i32,
    icon_gap: i32,
    close: i32,
    measure: Measure(@TypeOf(canvas)),
) void {
    const scale = state.scale;
    const unit: i32 = @intCast(@max(1, scale / 120));
    const tab = state.tabs[index];
    const active = index == layout.active;
    const hovered = switch (state.hover) {
        .tab => |i| i == index,
        else => false,
    };
    const place = layout.places.items[index];
    const rows = layout.rows;
    const rect = tab_bar.tab_rect(place, active, layout.grow, rows);

    // The colors: the plain bevel for the active tab; for an inactive tab,
    // the bevel dim over the caption behind it, with a lighter face under
    // the pointer. A tab with activity blinks (AC9): in one phase an
    // inactive tab has the plain bevel, and the active tab the dim face.
    var bevel = state.bevel;
    const blink = tab.activity and state.blink_on;
    if (!active and !blink) {
        bevel = inactive_bevel(state, place);
        if (hovered) bevel.face = tab_bar.lighter(bevel.face, tab_bar.hover_percent);
    } else if (active and blink) {
        bevel.face = inactive_face(state, place);
    }
    const face = bevel.face;
    // The edges end at the edge of the page; the face and the left edge of
    // the active tab go through it. On the bottom side the page edge is in
    // the first rows of the active tab, and its bevel below them.
    const edges_h = if (active) rows.edge - rows.top else rect.height;
    const bevel_y = if (rows.side == .bottom) rect.y + rect.height - edges_h else rect.y;
    for (tab_bar.bevel_fills(rect.width, edges_h, unit, rows.side)) |f| {
        canvas.fill(rect.x + f.x, bevel_y + f.y, f.width, f.height, part_color(f.part, face, bevel));
    }
    if (active) {
        for (tab_bar.page_edge_fills(rect.x, rect.width, rows, unit)) |f| {
            canvas.fill(f.x, f.y, f.width, f.height, part_color(f.part, face, state.bevel));
        }
    }

    // The icon and the title, centered on the inactive tabs.
    const band_h = rows.edge - rows.band_top;
    const band = rows.at_side(.{ .x = 0, .y = rows.band_top, .width = 0, .height = band_h });
    const fg = state.colors.button_text;
    var cx = place.x + pad;
    var icon: i32 = 0;
    if (tab.busy) {
        const size = l2p(decoration.icon_size, scale);
        spinner.draw(canvas, cx, band.y + @divFloor(band_h - size, 2), size, state.spinner_frame, fg);
        icon = size + icon_gap;
        cx += icon;
    } else if (icon_size > 0) if (tab.app_id) |app_id| {
        if (canvas.icon(app_id, cx, band.y + @divFloor(band_h - icon_size, 2), icon_size, fg)) {
            icon = icon_size + icon_gap;
            cx += icon;
        }
    };
    const title = tab.title;
    const room = tab_bar.text_room(place.width, pad, icon, close);
    const kept = tab_bar.fit(measure, title, room, Measure(@TypeOf(canvas)).width);
    layout.cut.items[index] = kept < title.len;
    if (kept > 0 or title.len == 0) {
        var buf: [4096]u8 = undefined;
        const label = if (kept == title.len) title else std.fmt.bufPrint(&buf, "{s}…", .{title[0..kept]}) catch title[0..kept];
        _ = canvas.text(label, cx, band.y + @divFloor(band_h - canvas.font_height(), 2), fg);
    }

    // The close button of the active tab: a toolbar button, flat until the
    // pointer is on it, pressed while the button is down.
    if (!active) return;
    const button = tab_bar.close_rect(place, unit, l2p(tab_bar.close_margin, scale), rows);
    layout.close = button;
    const raised = state.pressed or state.hover == .close;
    if (raised) {
        const tl = if (state.pressed) state.bevel.shadow else state.bevel.highlight;
        const br = if (state.pressed) state.bevel.highlight else state.bevel.shadow;
        canvas.fill(button.x, button.y, button.width, unit, tl);
        canvas.fill(button.x, button.y, unit, button.height, tl);
        canvas.fill(button.x, button.y + button.height - unit, button.width, unit, br);
        canvas.fill(button.x + button.width - unit, button.y, unit, button.height, br);
    }
    const shift: i32 = if (state.pressed) unit else 0;
    for (0..decoration.button_height) |by| {
        for (0..decoration.button_width) |bx| {
            if (decoration.button_pixel(false, bx, by) != .glyph) continue;
            canvas.fill(
                button.x + @as(i32, @intCast(bx)) * unit + shift,
                button.y + @as(i32, @intCast(by)) * unit + shift,
                unit, unit, fg,
            );
        }
    }
}


// The tests: a canvas of characters, with a font of 6 x 12 pixels.

const TestCanvas = struct {
    const width = 200;
    const height = 23;
    grid: [height][width]u8 = undefined,
    clip: ?decoration.Rect = null,
    texts: std.ArrayListUnmanaged([]const u8) = .empty,
    /// The dim face of an inactive tab (the letter D) and the same under
    /// the pointer (H), and its dim edges (`dim_edges`: the highlight w,
    /// the shadow s, the frame k): a test sets them, from the place of the
    /// tab.
    dim: u32 = 0,
    dim_hover: u32 = 0,
    dim_edges: ?palette.Bevel = null,

    fn init() TestCanvas {
        var c: TestCanvas = .{};
        for (&c.grid) |*row| @memset(row, '.');
        return c;
    }

    fn deinit(self: *TestCanvas) void {
        for (self.texts.items) |s| testing.allocator.free(s);
        self.texts.deinit(testing.allocator);
    }

    /// An empty canvas again, for a second draw; `dim`, `dim_hover` and
    /// `dim_edges` stay.
    fn reset(self: *TestCanvas) void {
        self.deinit();
        self.texts = .empty;
        self.clip = null;
        for (&self.grid) |*row| @memset(row, '.');
    }

    /// A character for a color: the face F, the highlight W, the shadow S,
    /// the frame K, the tag T, the glyph of the close button X, the dim
    /// face of an inactive tab D, the same under the pointer H, its dim
    /// edges w, s and k, else ?.
    fn char_of(self: *const TestCanvas, rgba: u32) u8 {
        return switch (rgba) {
            0xc0c0c0ff => 'F',
            0xffffffff => 'W',
            0x808080ff => 'S',
            0x000000ff => 'K',
            0x008080ff => 'T',
            0x000000fe => 'X',
            else => if (rgba == self.dim) 'D' else if (rgba == self.dim_hover) 'H' else self.char_of_dim_edge(rgba),
        };
    }

    fn char_of_dim_edge(self: *const TestCanvas, rgba: u32) u8 {
        const edges = self.dim_edges orelse return '?';
        if (rgba == edges.highlight) return 'w';
        if (rgba == edges.shadow) return 's';
        if (rgba == edges.frame) return 'k';
        return '?';
    }

    pub fn fill(self: *TestCanvas, x: i32, y: i32, w: i32, h: i32, rgba: u32) void {
        if (w <= 0 or h <= 0) return;
        var row = y;
        while (row < y + h) : (row += 1) {
            var col = x;
            while (col < x + w) : (col += 1) {
                if (col < 0 or row < 0 or col >= width or row >= height) continue;
                if (self.clip) |c| if (!c.contains(col, row)) continue;
                self.grid[@intCast(row)][@intCast(col)] = self.char_of(rgba);
            }
        }
    }

    pub fn text(self: *TestCanvas, str: []const u8, x: i32, y: i32, rgba: u32) i32 {
        _ = x;
        _ = y;
        _ = rgba;
        // A copy: the label with the ellipsis is in a buffer of the caller.
        const copy = testing.allocator.dupe(u8, str) catch return 0;
        self.texts.append(testing.allocator, copy) catch testing.allocator.free(copy);
        return self.text_width(str);
    }

    pub fn text_width(_: *TestCanvas, str: []const u8) i32 {
        const n: i32 = @intCast(std.unicode.utf8CountCodepoints(str) catch str.len);
        return 6 * n;
    }

    pub fn font_height(_: *TestCanvas) i32 {
        return 12;
    }

    pub fn icon(_: *TestCanvas, app_id: []const u8, _: i32, _: i32, _: i32, _: u32) bool {
        return mem.eql(u8, app_id, "with-icon");
    }

    pub fn push_clip(self: *TestCanvas, x: i32, y: i32, w: i32, h: i32) void {
        self.clip = .{ .x = x, .y = y, .width = w, .height = h };
    }

    pub fn pop_clip(self: *TestCanvas) void {
        self.clip = null;
    }
};

const test_state: State = .{
    .tabs = &.{ .{ .title = "one", .app_id = null }, .{ .title = "two", .app_id = "with-icon" } },
    .active = 1,
    .sandbox = .{ .name = "code", .color = 0x008080ff },
    .focused = true,
    .colors = .{ .start = 0x0a246aff, .end = 0xa6caf0ff, .text = 0xffffffff, .button_text = 0x000000fe },
    .bevel = .{ .face = 0xc0c0c0ff, .highlight = 0xffffffff, .shadow = 0x808080ff, .frame = 0x000000ff, .outline = 0 },
    .hover = .none,
    .pressed = false,
    .icons = true,
    .scale = 120,
    .x0 = 0,
    .x1 = TestCanvas.width,
    .caption_x0 = 0,
    .caption_x1 = TestCanvas.width,
    // The rows of a title bar of 23 pixels: the active tab from the row 3,
    // the inactive tabs from the row 4 to the page edge at the row 22.
    .rows = .{ .top = 3, .band_top = 4, .edge = 22, .bottom = 23 },
};

test "draw: the tag with its margin, then the tabs; the active tab is wider and goes through the page edge" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    try draw(&canvas, testing.allocator, test_state, &layout);

    // The tag: 4 characters of 6 pixels and a padding of 4 (12 / 3) on each
    // side, 4 from the left end and 4 from the top; 14 rows (22 - 2 * 4).
    try testing.expectEqual(decoration.Rect{ .x = 4, .y = 4, .width = 32, .height = 14 }, layout.tag.?);
    try testing.expectEqualStrings("code", canvas.texts.items[0]);
    // The tabs start after the tag and its margin, grow (2) further.
    try testing.expectEqual(@as(usize, 2), layout.places.items.len);
    try testing.expectEqual(@as(i32, 4 + 32 + 4 + 2), layout.places.items[0].x);
    // The natural width of "one": padding 6, 18 of text, and the room of
    // the close button (6 + 16 + 3).
    try testing.expectEqual(@as(i32, 6 + 18 + 25), layout.places.items[0].width);
    // "two" has an icon: 16 and a gap of 3 more.
    try testing.expectEqual(@as(i32, 6 + 19 + 18 + 25), layout.places.items[1].width);

    // The bevel of the inactive tab is dim, from its place on the caption:
    // a second draw with the letters D, w, s and k for it.
    const p0 = layout.places.items[0];
    canvas.dim = inactive_face(test_state, p0);
    canvas.dim_edges = inactive_bevel(test_state, p0);
    canvas.reset();
    try draw(&canvas, testing.allocator, test_state, &layout);

    // The inactive tab stands on the page edge: its top row is the dim
    // highlight at the row 4, from its left corner.
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[4][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[4][@intCast(p0.x + 2)]);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[10][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[10][@intCast(p0.x + 5)]);
    // Nothing of the inactive tab in the row 3 or on the page edge.
    try testing.expectEqual(@as(u8, '.'), canvas.grid[3][@intCast(p0.x + 5)]);
    // The active tab: one row higher, 2 wider on each side (over the right
    // end of the inactive tab), its face through the page edge (row 22).
    const p1 = layout.places.items[1];
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[3][@intCast(p1.x)]);
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[10][@intCast(p1.x - 2)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[22][@intCast(p1.x + 5)]);
    // Its shadow and frame columns stop above the page edge.
    try testing.expectEqual(@as(u8, 'S'), canvas.grid[21][@intCast(p1.x + p1.width + 2 - 2)]);
    try testing.expectEqual(@as(u8, 'K'), canvas.grid[21][@intCast(p1.x + p1.width + 2 - 1)]);
    try testing.expectEqual(@as(u8, '.'), canvas.grid[22][@intCast(p1.x + p1.width + 2 - 1)]);
    // The close button of the active tab, 3 from its right end, centered
    // on the inactive tabs: its glyph in the button text color.
    const close = layout.close.?;
    try testing.expectEqual(decoration.Rect{ .x = p1.x + p1.width - 3 - 16, .y = 4 + 2, .width = 16, .height = 14 }, close);
    try testing.expectEqual(@as(u8, 'X'), canvas.grid[@intCast(close.y + 3)][@intCast(close.x + 4)]);
    // Flat: no edge around the button.
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[@intCast(close.y)][@intCast(close.x + 5)]);
    // The titles.
    try testing.expectEqualStrings("one", canvas.texts.items[1]);
    try testing.expectEqualStrings("two", canvas.texts.items[2]);
}

test "tag_color: the color of the sandbox; the shadow of the bevel for the host; dim without the focus" {
    const bevel: palette.Bevel = .{ .shadow = 0x808080ff };
    try testing.expectEqual(@as(u32, 0x008080ff), tag_color(.{ .name = "code", .color = 0x008080ff }, bevel, true));
    try testing.expectEqual(sandbox.dim(0x008080ff), tag_color(.{ .name = "code", .color = 0x008080ff }, bevel, false));
    // The host: the shadow of the theme, whatever `color` is.
    try testing.expectEqual(@as(u32, 0x808080ff), tag_color(.{ .name = "host", .color = 0x008080ff, .host = true }, bevel, true));
    try testing.expectEqual(sandbox.dim(0x808080ff), tag_color(.{ .name = "host", .color = 0, .host = true }, bevel, false));
    // A warning is never dim.
    try testing.expectEqual(@as(u32, 0xff0000ff), tag_color(.{ .name = "!!! code", .color = 0xff0000ff, .warning = true }, bevel, false));
}

test "draw: the tag of the host reads host on the shadow of the bevel (HW7)" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    var state = test_state;
    state.sandbox = .{ .name = "host", .color = 0x008080ff, .host = true };
    try draw(&canvas, testing.allocator, state, &layout);
    // The same place as the tag of a sandbox of 4 letters; its fill is the
    // shadow (S), not the color of the sandbox (T).
    const tag = layout.tag.?;
    try testing.expectEqual(decoration.Rect{ .x = 4, .y = 4, .width = 32, .height = 14 }, tag);
    try testing.expectEqualStrings("host", canvas.texts.items[0]);
    try testing.expectEqual(@as(u8, 'S'), canvas.grid[@intCast(tag.y + 1)][@intCast(tag.x + 1)]);
    try testing.expectEqual(@as(u8, 'S'), canvas.grid[@intCast(tag.y + tag.height - 1)][@intCast(tag.x + tag.width - 1)]);
    try testing.expectEqual(@as(usize, 2), layout.places.items.len);
    try testing.expectEqual(@as(i32, 4 + 32 + 4 + 2), layout.places.items[0].x);
    // The pointer on the tag: lighter than the shadow.
    state.hover = .tag;
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, '?'), canvas.grid[@intCast(tag.y + 1)][@intCast(tag.x + 1)]);
}

test "draw: an inactive tab has the dim bevel of its place on the caption, a lighter face under the pointer; the active tab the plain bevel" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    try draw(&canvas, testing.allocator, test_state, &layout);
    const p0 = layout.places.items[0];
    const p1 = layout.places.items[1];
    // The face of the inactive tab: the face of the bevel over the caption
    // at the center of the tab (the gradient of the test colors over the
    // 200 columns of the canvas), then nearer to its gray.
    const behind = decoration.gradient(test_state.colors.start, test_state.colors.end, p0.x + @divFloor(p0.width, 2), TestCanvas.width);
    const dim = tab_bar.dimmed(test_state.bevel.face, behind, tab_bar.dim_opacity_percent, tab_bar.dim_desaturate_percent);
    try testing.expectEqual(dim, inactive_face(test_state, p0));
    try testing.expect(dim != test_state.bevel.face);
    // A tab farther to the right is over a lighter caption: another face.
    try testing.expect(inactive_face(test_state, p1) != dim);
    // The edges are dim over the same caption.
    const edges = inactive_bevel(test_state, p0);
    try testing.expectEqual(dim, edges.face);
    try testing.expectEqual(tab_bar.dimmed(test_state.bevel.highlight, behind, tab_bar.dim_opacity_percent, tab_bar.dim_desaturate_percent), edges.highlight);
    try testing.expectEqual(tab_bar.dimmed(test_state.bevel.shadow, behind, tab_bar.dim_opacity_percent, tab_bar.dim_desaturate_percent), edges.shadow);
    try testing.expectEqual(tab_bar.dimmed(test_state.bevel.frame, behind, tab_bar.dim_opacity_percent, tab_bar.dim_desaturate_percent), edges.frame);

    canvas.dim = dim;
    canvas.dim_edges = edges;
    canvas.dim_hover = tab_bar.lighter(dim, tab_bar.hover_percent);
    canvas.reset();
    try draw(&canvas, testing.allocator, test_state, &layout);
    // The face of the inactive tab is dim inside its dim highlight edges,
    // down to its last row; the active tab keeps its colors, also where it
    // goes through the page edge.
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[5][@intCast(p0.x + 1)]);
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[21][@intCast(p0.x + 5)]);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[5][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[5][@intCast(p1.x - 2)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[5][@intCast(p1.x + 1)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[22][@intCast(p1.x + 5)]);

    // The pointer on the inactive tab: a face lighter than dim, not the
    // plain face; the edges stay dim.
    var state = test_state;
    state.hover = .{ .tab = 0 };
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'H'), canvas.grid[5][@intCast(p0.x + 1)]);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[5][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[5][@intCast(p1.x + 1)]);
    // The pointer on the active tab changes no face.
    state.hover = .{ .tab = 1 };
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[5][@intCast(p1.x + 1)]);
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[5][@intCast(p0.x + 1)]);

    // Below the page (the row of a pane at its bottom): the same faces.
    state.hover = .none;
    state.rows.side = .bottom;
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[5][@intCast(p0.x + 1)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[5][@intCast(p1.x + 1)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[0][@intCast(p1.x + 5)]);
}

test "draw: the hover and the pressed close button" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    var state = test_state;
    state.hover = .close;
    try draw(&canvas, testing.allocator, state, &layout);
    const close = layout.close.?;
    // Raised: the highlight at the top and the left, the shadow at the
    // bottom and the right.
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[@intCast(close.y)][@intCast(close.x + 5)]);
    try testing.expectEqual(@as(u8, 'S'), canvas.grid[@intCast(close.y + close.height - 1)][@intCast(close.x + 5)]);
    try testing.expectEqual(Hover.close, layout.hover_at(close.x + 1, close.y + 1));

    state.pressed = true;
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'S'), canvas.grid[@intCast(close.y)][@intCast(close.x + 5)]);
    // The glyph moves one pixel down and right.
    try testing.expectEqual(@as(u8, 'X'), canvas.grid[@intCast(close.y + 4)][@intCast(close.x + 5)]);
    try testing.expectEqual(Hover.tag, layout.hover_at(5, 5));
    try testing.expectEqual(Hover{ .tab = 0 }, layout.hover_at(layout.places.items[0].x + 1, 10));
    try testing.expectEqual(Hover.none, layout.hover_at(layout.places.items[0].x + 1, 3));
}

test "draw: the tabs below the page are the mirror image, the shadow and the frame at their bottom" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    var state = test_state;
    state.rows.side = .bottom;
    try draw(&canvas, testing.allocator, state, &layout);

    // The tag: 4 from the top and the bottom of the caption, which is now
    // the rows 1 to 22.
    try testing.expectEqual(decoration.Rect{ .x = 4, .y = 5, .width = 32, .height = 14 }, layout.tag.?);
    // The inactive tab hangs from the page edge: the rows 1 to 18. Its left
    // column is the dim highlight down to the frame row, its two last rows
    // the dim shadow (inside the frame) and the dim frame over the whole
    // width.
    const p0 = layout.places.items[0];
    canvas.dim = inactive_face(state, p0);
    canvas.dim_edges = inactive_bevel(state, p0);
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[1][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[16][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[17][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 's'), canvas.grid[17][@intCast(p0.x + 1)]);
    try testing.expectEqual(@as(u8, 's'), canvas.grid[17][@intCast(p0.x + 5)]);
    try testing.expectEqual(@as(u8, 'k'), canvas.grid[18][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'k'), canvas.grid[18][@intCast(p0.x + 5)]);
    try testing.expectEqual(@as(u8, '.'), canvas.grid[19][@intCast(p0.x + 5)]);
    // Nothing of the inactive tab on the page edge (the row 0).
    try testing.expectEqual(@as(u8, '.'), canvas.grid[0][@intCast(p0.x + 5)]);
    // The active tab: the rows 0 to 19, its left edge and its face through
    // the page edge, its frame row at the bottom.
    const p1 = layout.places.items[1];
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[0][@intCast(p1.x - 2)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[0][@intCast(p1.x + 5)]);
    try testing.expectEqual(@as(u8, 'K'), canvas.grid[19][@intCast(p1.x + 5)]);
    // Its shadow and frame columns start below the page edge.
    try testing.expectEqual(@as(u8, '.'), canvas.grid[0][@intCast(p1.x + p1.width + 1)]);
    try testing.expectEqual(@as(u8, 'S'), canvas.grid[1][@intCast(p1.x + p1.width)]);
    try testing.expectEqual(@as(u8, 'K'), canvas.grid[1][@intCast(p1.x + p1.width + 1)]);
    // The close button, centered on the inactive tabs (the rows 1 to 18).
    const close = layout.close.?;
    try testing.expectEqual(decoration.Rect{ .x = p1.x + p1.width - 3 - 16, .y = 3, .width = 16, .height = 14 }, close);
    try testing.expectEqual(@as(u8, 'X'), canvas.grid[@intCast(close.y + 3)][@intCast(close.x + 4)]);
    // The pointer finds the tabs at their new places.
    try testing.expectEqual(Hover{ .tab = 0 }, layout.hover_at(p0.x + 1, 10));
    try testing.expectEqual(Hover.none, layout.hover_at(p0.x + 1, 20));
    try testing.expectEqual(Hover{ .tab = 1 }, layout.hover_at(p1.x + 1, 19));
    try testing.expectEqual(Hover.tag, layout.hover_at(5, 6));
    // The mark of a drop: from the page edge to one row below the active tab.
    try testing.expectEqual(decoration.Rect{ .x = p1.x - 1, .y = 0, .width = 2, .height = 21 }, layout.drop_mark(1, 1).?);
}

test "draw: a long title is cut with an ellipsis, and the tabs share a narrow bar" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    var state = test_state;
    state.sandbox = null;
    state.tabs = &.{ .{ .title = "a very long title of a window" }, .{ .title = "short" } };
    state.active = 0;
    try draw(&canvas, testing.allocator, state, &layout);
    // Without a tag, the tabs start after the margin of the close button
    // (2) and grow (2).
    try testing.expectEqual(@as(i32, 4), layout.places.items[0].x);
    try testing.expectEqual(@as(?decoration.Rect, null), layout.tag);
    // The room: 200 - 4 - 2 (grow at the right) = 194; "short" is 6 + 30 +
    // 25 = 61, the long title gets the rest.
    try testing.expectEqual(@as(i32, 61), layout.places.items[1].width);
    try testing.expectEqual(@as(i32, 194 - 61), layout.places.items[0].width);
    // The inactive tab comes first, then the active one; its label ends
    // with the ellipsis.
    try testing.expectEqualStrings("short", canvas.texts.items[0]);
    try testing.expect(mem.endsWith(u8, canvas.texts.items[1], "…"));
    try testing.expectEqualSlices(bool, &.{ true, false }, layout.cut.items);
    try testing.expectEqual(@as(usize, 1), layout.drop_index(layout.places.items[1].x + 20));
    try testing.expectEqual(@as(usize, 2), layout.drop_index(layout.places.items[1].x + 40));
}

test "draw: a tab with activity blinks: full in one phase, its own look in the other (AC9)" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    var tabs = [_]Tab{ test_state.tabs[0], test_state.tabs[1] };
    tabs[0].activity = true;
    tabs[1].activity = true;
    var state = test_state;
    state.tabs = &tabs;
    try draw(&canvas, testing.allocator, state, &layout);
    const p0 = layout.places.items[0];
    const p1 = layout.places.items[1];
    canvas.dim = inactive_face(state, p0);
    canvas.dim_edges = inactive_bevel(state, p0);
    // The phase off: the inactive tab dim, the active tab plain.
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[5][@intCast(p0.x + 1)]);
    try testing.expectEqual(@as(u8, 'w'), canvas.grid[5][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[5][@intCast(p1.x + 1)]);
    // The phase on: the inactive tab has the plain bevel (full opacity),
    // and the active tab the dim face of its place.
    state.blink_on = true;
    canvas.dim = inactive_face(state, p1);
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'F'), canvas.grid[5][@intCast(p0.x + 1)]);
    try testing.expectEqual(@as(u8, 'W'), canvas.grid[5][@intCast(p0.x)]);
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[5][@intCast(p1.x + 1)]);
    // A tab without activity does not blink.
    tabs[0].activity = false;
    canvas.dim = inactive_face(state, p0);
    canvas.reset();
    try draw(&canvas, testing.allocator, state, &layout);
    try testing.expectEqual(@as(u8, 'D'), canvas.grid[5][@intCast(p0.x + 1)]);
}

test "draw: a busy tab has the spinner in place of the icon, also without icons (AC8)" {
    var canvas = TestCanvas.init();
    defer canvas.deinit();
    var layout: Layout = .{};
    defer layout.deinit(testing.allocator);
    var tabs = [_]Tab{ .{ .title = "abc" }, .{ .title = "abc", .busy = true } };
    var state = test_state;
    state.tabs = &tabs;
    state.icons = false;
    try draw(&canvas, testing.allocator, state, &layout);
    // The busy tab is wider by the room of the spinner, and the spinner
    // draws in it, in the text color with its alpha.
    const w0 = layout.places.items[0].width;
    const w1 = layout.places.items[1].width;
    try testing.expectEqual(w0 + decoration.icon_size + tab_bar.icon_gap, w1);
    var marks: usize = 0;
    const p1 = layout.places.items[1];
    for (canvas.grid) |row| for (row[@intCast(p1.x)..@intCast(p1.x + p1.width)]) |c| {
        if (c == '?') marks += 1;
    };
    try testing.expect(marks > 10);
}
