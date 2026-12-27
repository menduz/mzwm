//! The tab bar of a host window, without Wayland objects: the places of the
//! tag of the sandbox and of the tabs, and the pixels of a tab. title_bar.zig
//! draws a tab bar in the title bar of a host window, and bar.zig draws one
//! in the bar for a host window without title bar; the playground
//! (src/playground/) draws with this file too, in a browser. `zig build
//! test` runs the tests below.
//!
//! A host window is the window of a cgroup (a sandbox) in the layout: its
//! title bar shows the tag of the sandbox first, then a tab for each window
//! of the cgroup in it, and the client of the active tab shows below. Refer
//! to tabs.zig for which windows share a host window.
//!
//! The look is the tab control of Windows ("Official Guidelines for User
//! Interface Developers and Designers", 2001: Figure 8.40, and the border
//! styles of chapter 14; the pixels below come from the bitmap of the
//! figure): the tabs stand side by side on the top edge of the page (a
//! highlight line); the active tab starts 1 pixel above the others, is
//! `grow` pixels wider on each side, over the edges of its neighbors, and its
//! face goes through the top edge of the page, while its shadow and frame
//! columns stop above that line. A tab is a raised button with square
//! corners (the figure cuts the two top corners by 2 pixels; kwm does not):
//! the highlight at its top and its left, the shadow and the frame at its
//! right. An inactive tab has a dim face: the face over the caption behind
//! the tab, then nearer to its gray (`dimmed`); the active tab keeps the
//! plain face, and the pointer lightens an inactive tab (`lighter`).
//!
//! A tab bar below the page (`Rows.side = .bottom`: the playground puts the
//! row of a pane below the top row at its bottom) is the mirror image: the
//! page edge in its first rows, the tabs hanging from it, the shadow and the
//! frame at their bottom, and the active tab one pixel lower than the others.

const std = @import("std");
const testing = std.testing;

const decoration = @import("../decoration.zig");


// Logical pixels.

/// The inactive tabs start this far below the top of the caption of the tab
/// bar. They are as tall as the caption of a title bar.
pub const tab_top = 4;
/// The active tab starts this much higher than the inactive tabs.
pub const selected_rise = 1;
/// The active tab is this much wider on each side.
pub const grow = 2;
/// The space at the left and at the right of the label of a tab.
pub const padding = 6;
/// The space between two tabs. The tabs touch.
pub const gap = 0;
/// The margin of the tag of the sandbox on each of its four sides: the badge
/// is centered on the caption, and the tabs start after it.
pub const tag_margin = 4;
/// The space between the icon and the title in a tab.
pub const icon_gap = 3;
/// The close button of the active tab is this far from the right end of the
/// tab. Every tab keeps the room of the button, so the widths do not change
/// with the active tab; only the active tab shows it.
pub const close_margin = 3;
pub const min_width = 48;
pub const max_width = 220;
/// The hovered tag and tab are this percent nearer to white.
pub const hover_percent = 20;
/// The face and the edges of an inactive tab are this percent opaque over
/// the caption behind the tab; the rest is the caption (`dimmed`).
pub const dim_opacity_percent = 35;
/// The colors of an inactive tab are then this percent nearer to their
/// gray. 0: the tab blends with the caption; a gray over a bright caption
/// looks darker.
pub const dim_desaturate_percent = 0;

/// The caption of a tab bar: `tab_top` taller than the caption of a title
/// bar. `height` has the top edge of the page below the caption, as
/// decoration.height has the line below the caption.
pub const caption_height = tab_top + decoration.caption_height;
pub const height = caption_height + (decoration.height - decoration.caption_height);


/// The side of the page where the tabs are: the tab control of Windows has
/// them at the top (Figure 8.40), or at the bottom, upside down.
pub const Side = enum { top, bottom };


/// The rows of a tab bar in physical pixels: `top` is the first row of the
/// active tab, `band_top` the first row of the inactive tabs (and of the
/// labels of all the tabs), `edge` the first row of the top edge of the
/// page, and `bottom` the row after the last one. The inactive tabs end at
/// `edge`; the active tab ends at `bottom`. With `side = .bottom` the four
/// values are the same, and each place is the mirror image in the rows 0 to
/// `bottom` (`at_side`): the page edge in the first rows, the inactive tabs
/// below it, the active tab down to the last row.
pub const Rows = struct {
    top: i32,
    band_top: i32,
    edge: i32,
    bottom: i32,
    side: Side = .top,

    /// The rectangle `r`, given for the tabs at the top, at its place on
    /// `side`: the same for `.top`, the mirror image in the rows 0 to
    /// `bottom` for `.bottom`.
    pub fn at_side(self: Rows, r: decoration.Rect) decoration.Rect {
        if (self.side == .top) return r;
        return .{ .x = r.x, .y = self.bottom - r.y - r.height, .width = r.width, .height = r.height };
    }
};


/// The place of a tab along the bar, in physical pixels. The active tab is
/// drawn `grow` wider on each side of its place.
pub const Place = struct {
    x: i32,
    width: i32,
};


/// The widths of the tabs with the natural widths `naturals` in `avail`
/// pixels, with `gap_` pixels between them, into `widths`. Each tab gets its
/// natural width when all of them fit; else the wide tabs get the same
/// width, the largest that fits (as the tabs of a browser), not less than
/// `min`.
pub fn fit_widths(naturals: []const i32, widths: []i32, avail: i32, gap_: i32, min: i32) void {
    std.debug.assert(widths.len == naturals.len);
    const n: i32 = @intCast(naturals.len);
    if (n == 0) return;
    var room: i64 = avail - gap_ * (n - 1);
    @memset(widths, -1);
    var left = n;
    // A tab that fits below the share of the room keeps its natural width;
    // the others share the rest. Repeat while a tab fits: the share grows.
    while (left > 0) {
        const cap = @divFloor(room, left);
        var changed = false;
        for (naturals, widths) |natural, *width| {
            if (width.* == -1 and natural <= cap) {
                width.* = natural;
                room -= natural;
                left -= 1;
                changed = true;
            }
        }
        if (!changed) break;
    }
    const cap: i32 = @intCast(@max(0, if (left > 0) @divFloor(room, left) else 0));
    for (naturals, widths) |natural, *width| {
        if (width.* == -1) width.* = @max(min, @min(natural, cap));
    }
}


/// The natural width of a tab: the padding, the icon (0 without an icon,
/// else the icon and `icon_gap`), the title, and the room of the close
/// button; between `min` and `max`.
pub fn natural_width(text_width: i32, icon: i32, pad: i32, close: i32, min: i32, max: i32) i32 {
    return @min(max, @max(min, pad + icon + text_width + close));
}


/// The room at the right end of each tab for the close button: the gap after
/// the title, the button, and its margin. `unit` is the physical size of a
/// logical pixel of the button.
pub fn close_room(pad: i32, unit: i32, margin: i32) i32 {
    return pad + decoration.button_width * unit + margin;
}


/// The room of the title in a tab of `width` pixels.
pub fn text_room(width: i32, pad: i32, icon: i32, close: i32) i32 {
    return @max(0, width - pad - icon - close);
}


/// The room of the tabs between `x0` and `x1`, for `fit_widths`: the first
/// tab starts `grow_` after `x0` and the last one ends `grow_` before `x1`,
/// for the active tab that grows to each side.
pub fn tabs_room(x0: i32, x1: i32, grow_: i32) i32 {
    return @max(0, x1 - x0 - 2 * grow_);
}


/// The places of the tabs with the widths `widths`, from `x0`.
pub fn place_tabs(widths: []const i32, places: []Place, x0: i32, gap_: i32, grow_: i32) void {
    var x = x0 + grow_;
    for (widths, places) |width, *place| {
        place.* = .{ .x = x, .width = width };
        x += width + gap_;
    }
}


/// The rectangle of the tab at `place`: the active tab `grow_` wider on each
/// side, from `rows.top` to `rows.bottom`; an inactive tab from
/// `rows.band_top` to `rows.edge`; on the side of the rows.
pub fn tab_rect(place: Place, active: bool, grow_: i32, rows: Rows) decoration.Rect {
    if (active) {
        return rows.at_side(.{ .x = place.x - grow_, .y = rows.top, .width = place.width + 2 * grow_, .height = rows.bottom - rows.top });
    }
    return rows.at_side(.{ .x = place.x, .y = rows.band_top, .width = place.width, .height = rows.edge - rows.band_top });
}


/// The tab at `x` along the bar: the active tab with its grown sides comes
/// first (it is above its neighbors), then the other tabs. null: no tab.
pub fn tab_at(places: []const Place, active: usize, grow_: i32, x: i32) ?usize {
    if (active < places.len) {
        const p = places[active];
        if (x >= p.x - grow_ and x < p.x + p.width + grow_) return active;
    }
    for (places, 0..) |p, i| {
        if (x >= p.x and x < p.x + p.width) return i;
    }
    return null;
}


/// The index of a drop at `x`: the number of tabs with the center before
/// `x`.
pub fn drop_index(places: []const Place, x: i32) usize {
    var index: usize = 0;
    for (places) |p| {
        if (p.x + @divFloor(p.width, 2) < x) index += 1;
    }
    return index;
}


/// The x of the mark of a drop at `index` between the tabs: at the left end
/// of the tab `index`, or after the last tab.
pub fn drop_mark_x(places: []const Place, index: usize, gap_: i32) i32 {
    if (index < places.len) return places[index].x - @divFloor(gap_ + 1, 2);
    const last = places[places.len - 1];
    return last.x + last.width + @divFloor(gap_, 2);
}


/// The close button of the active tab at `place`, centered on the inactive
/// tabs. `unit` is the physical size of a logical pixel.
pub fn close_rect(place: Place, unit: i32, margin: i32, rows: Rows) decoration.Rect {
    const w = decoration.button_width * unit;
    const h = decoration.button_height * unit;
    return rows.at_side(.{
        .x = place.x + place.width - margin - w,
        .y = rows.band_top + @divFloor(rows.edge - rows.band_top - h, 2),
        .width = w,
        .height = h,
    });
}


/// The badge of the tag of the sandbox, `text_width` wide with `pad` on each
/// side of the text, at `x`: `margin` from the top and the bottom of the
/// caption (`edge` rows), thus centered; at least as tall as the text
/// (`text_height`), with a smaller margin in a low bar.
pub fn tag_rect(x: i32, edge: i32, margin: i32, text_width: i32, pad: i32, text_height: i32) decoration.Rect {
    const m = @min(margin, @max(0, @divFloor(edge - text_height, 2)));
    return .{ .x = x, .y = m, .width = text_width + 2 * pad, .height = edge - 2 * m };
}


/// A part of a tab.
pub const Part = enum { face, highlight, shadow, frame };

pub const Fill = struct {
    part: Part,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
};


/// The fills of a tab of `w` × `h` pixels at (0, 0), with the unit `u` (the
/// physical size of a logical pixel): a raised button with square corners.
/// On the top side: the highlight along the top (up to the frame column)
/// and down the left, the shadow column and the frame column at the right
/// (the shadow below the highlight row, the frame to the top corner), and
/// no line at the bottom. On the bottom side the tab hangs from the page:
/// the highlight down the left (to the frame row), the shadow and the frame
/// at the right and at the bottom (the shadow row inside the frame row and
/// the frame column), and no line at the top. A fill of width or height 0
/// or less draws nothing (the top side has one).
pub fn bevel_fills(w: i32, h: i32, u: i32, side: Side) [6]Fill {
    const none: Fill = .{ .part = .face, .x = 0, .y = 0, .width = 0, .height = 0 };
    if (side == .top) return .{
        .{ .part = .face, .x = 0, .y = 0, .width = w, .height = h },
        .{ .part = .highlight, .x = 0, .y = 0, .width = w - u, .height = u },
        .{ .part = .highlight, .x = 0, .y = 0, .width = u, .height = h },
        .{ .part = .shadow, .x = w - 2 * u, .y = u, .width = u, .height = h - u },
        .{ .part = .frame, .x = w - u, .y = 0, .width = u, .height = h },
        none,
    };
    return .{
        .{ .part = .face, .x = 0, .y = 0, .width = w, .height = h },
        .{ .part = .highlight, .x = 0, .y = 0, .width = u, .height = h - u },
        .{ .part = .shadow, .x = w - 2 * u, .y = 0, .width = u, .height = h - 2 * u },
        .{ .part = .frame, .x = w - u, .y = 0, .width = u, .height = h },
        .{ .part = .shadow, .x = u, .y = h - 2 * u, .width = w - 2 * u, .height = u },
        .{ .part = .frame, .x = 0, .y = h - u, .width = w, .height = u },
    };
}


/// The fills of the active tab on the edge of the page (the rows from
/// `rows.edge` to `rows.bottom`, on the side of the rows): its left edge and
/// its face go through the line, not its shadow and frame columns. `x` and
/// `w` are the grown rectangle of the tab.
pub fn page_edge_fills(x: i32, w: i32, rows: Rows, u: i32) [2]Fill {
    const eh = rows.bottom - rows.edge;
    const left = rows.at_side(.{ .x = x, .y = rows.edge, .width = u, .height = eh });
    const face = rows.at_side(.{ .x = x + u, .y = rows.edge, .width = w - 3 * u, .height = eh });
    return .{
        .{ .part = .highlight, .x = left.x, .y = left.y, .width = left.width, .height = left.height },
        .{ .part = .face, .x = face.x, .y = face.y, .width = face.width, .height = face.height },
    };
}


/// A color 0xRRGGBBAA, `percent` nearer to white: the hovered tag and tab.
pub fn lighter(color: u32, percent: u32) u32 {
    var result: u32 = color & 0xff;
    inline for (.{ 24, 16, 8 }) |shift| {
        const v: u32 = (color >> shift) & 0xff;
        result |= (v + @divFloor((255 - v) * percent, 100)) << shift;
    }
    return result;
}


/// A channel `from`, `percent` of the way to `to`.
fn toward(from: i32, to: i32, percent: i32) i32 {
    return from + @divFloor((to - from) * percent, 100);
}


/// The face of an inactive tab, 0xRRGGBBAA: `face` with the opacity
/// `opacity_percent` over `behind` (the caption of the row at the tab), then
/// `desaturate_percent` nearer to its gray (the luma of Rec. 601, the gray
/// of the same lightness). The alpha of `face` stays. 100 and 0 give `face`,
/// 0 and 0 give `behind`. The active tab keeps the plain face, so it stands
/// out of the row.
pub fn dimmed(face: u32, behind: u32, opacity_percent: u32, desaturate_percent: u32) u32 {
    const opacity: i32 = @intCast(opacity_percent);
    const desaturate: i32 = @intCast(desaturate_percent);
    var channels: [3]i32 = undefined;
    inline for (.{ 24, 16, 8 }, 0..) |shift, i| {
        const f: i32 = @intCast((face >> shift) & 0xff);
        const b: i32 = @intCast((behind >> shift) & 0xff);
        channels[i] = toward(b, f, opacity);
    }
    const gray = @divFloor(299 * channels[0] + 587 * channels[1] + 114 * channels[2], 1000);
    var result: u32 = face & 0xff;
    inline for (.{ 24, 16, 8 }, 0..) |shift, i| {
        result |= @as(u32, @intCast(toward(channels[i], gray, desaturate))) << shift;
    }
    return result;
}


/// The number of bytes of `text` that fit in `room` pixels with an ellipsis
/// after them, or `text.len` when the whole text fits. `measure(context,
/// text, ellipsis)` gives the width of `text`, with an ellipsis after it
/// when `ellipsis` is true. The cut is at the start of a code point, and
/// the spaces before the ellipsis go.
pub fn fit(
    context: anytype,
    text: []const u8,
    room: i32,
    comptime measure: fn (@TypeOf(context), []const u8, bool) i32,
) usize {
    if (measure(context, text, false) <= room) return text.len;
    var cut = text.len;
    while (cut > 0) {
        cut -= 1;
        // A continuation byte of UTF-8 is not the start of a code point.
        if (text[cut] & 0xc0 == 0x80) continue;
        const kept = std.mem.trimEnd(u8, text[0..cut], " ");
        if (measure(context, kept, true) <= room) return kept.len;
    }
    return 0;
}


// The tests.

test "the caption of a tab bar is tab_top taller than the caption of a title bar" {
    try testing.expectEqual(@as(i32, 22), caption_height);
    try testing.expectEqual(@as(i32, 23), height);
    // The inactive tabs are as tall as the caption of a title bar; the
    // active tab is as tall as a title bar with its line.
    try testing.expectEqual(@as(i32, decoration.caption_height), caption_height - tab_top);
    try testing.expectEqual(@as(i32, decoration.height + 1), height - tab_top + selected_rise);
}

test "fit_widths: each tab its natural width when they fit" {
    var widths: [3]i32 = undefined;
    fit_widths(&.{ 100, 50, 80 }, &widths, 400, 0, 48);
    try testing.expectEqualSlices(i32, &.{ 100, 50, 80 }, &widths);
    // The gaps between the tabs count.
    fit_widths(&.{ 100, 50, 80 }, &widths, 232, 1, 48);
    try testing.expectEqualSlices(i32, &.{ 100, 50, 80 }, &widths);
}

test "fit_widths: the wide tabs share the room, the narrow ones keep their width" {
    var widths: [3]i32 = undefined;
    // 50 is below the share (83): it keeps its width; the others get
    // (250 - 50) / 2.
    fit_widths(&.{ 200, 50, 180 }, &widths, 250, 0, 48);
    try testing.expectEqualSlices(i32, &.{ 100, 50, 100 }, &widths);
    // Two rounds: 70 fits only after 50 is out of the share.
    var four: [4]i32 = undefined;
    fit_widths(&.{ 200, 50, 70, 180 }, &four, 340, 0, 48);
    try testing.expectEqualSlices(i32, &.{ 110, 50, 70, 110 }, &four);
}

test "fit_widths: not less than the minimum, also without room" {
    var widths: [2]i32 = undefined;
    fit_widths(&.{ 200, 200 }, &widths, 60, 0, 48);
    try testing.expectEqualSlices(i32, &.{ 48, 48 }, &widths);
    fit_widths(&.{ 200, 200 }, &widths, -10, 2, 48);
    try testing.expectEqualSlices(i32, &.{ 48, 48 }, &widths);
    var none: [0]i32 = .{};
    fit_widths(&.{}, &none, 100, 0, 48);
}

test "natural_width and the room of the title" {
    const close = close_room(6, 1, 3);
    try testing.expectEqual(@as(i32, 6 + 16 + 3), close);
    // The padding, the icon with its gap, the title and the close button.
    try testing.expectEqual(@as(i32, 6 + 19 + 120 + 25), natural_width(120, 16 + 3, 6, close, 48, 220));
    try testing.expectEqual(@as(i32, 220), natural_width(400, 19, 6, close, 48, 220));
    try testing.expectEqual(@as(i32, 48), natural_width(0, 0, 6, close, 48, 220));
    // The title gets what the padding, the icon and the button leave.
    try testing.expectEqual(@as(i32, 120), text_room(170, 6, 19, close));
    try testing.expectEqual(@as(i32, 0), text_room(40, 6, 19, close));
}

test "place_tabs: the first tab starts grow after x0, the tabs touch" {
    var places: [3]Place = undefined;
    place_tabs(&.{ 100, 50, 80 }, &places, 61, 0, 2);
    try testing.expectEqual(Place{ .x = 63, .width = 100 }, places[0]);
    try testing.expectEqual(Place{ .x = 163, .width = 50 }, places[1]);
    try testing.expectEqual(Place{ .x = 213, .width = 80 }, places[2]);
    // The room for fit_widths leaves grow on each side.
    try testing.expectEqual(@as(i32, 296), tabs_room(61, 361, 2));
    try testing.expectEqual(@as(i32, 0), tabs_room(61, 60, 2));
}

test "tab_rect: the active tab grows to each side and through the page edge" {
    const rows: Rows = .{ .top = 3, .band_top = 4, .edge = 22, .bottom = 23 };
    const place: Place = .{ .x = 63, .width = 100 };
    try testing.expectEqual(decoration.Rect{ .x = 61, .y = 3, .width = 104, .height = 20 }, tab_rect(place, true, 2, rows));
    try testing.expectEqual(decoration.Rect{ .x = 63, .y = 4, .width = 100, .height = 18 }, tab_rect(place, false, 2, rows));
}

test "the bottom side: each place is the mirror image in the rows 0 to bottom" {
    const rows: Rows = .{ .top = 3, .band_top = 4, .edge = 22, .bottom = 23, .side = .bottom };
    const place: Place = .{ .x = 63, .width = 100 };
    // The active tab down to the last row; the inactive tabs from the row
    // after the page edge (the row 0).
    try testing.expectEqual(decoration.Rect{ .x = 61, .y = 0, .width = 104, .height = 20 }, tab_rect(place, true, 2, rows));
    try testing.expectEqual(decoration.Rect{ .x = 63, .y = 1, .width = 100, .height = 18 }, tab_rect(place, false, 2, rows));
    // The close button centered on the inactive tabs (the rows 1 to 18).
    try testing.expectEqual(decoration.Rect{ .x = 63 + 100 - 3 - 16, .y = 1 + 2, .width = 16, .height = 14 }, close_rect(place, 1, 3, rows));
    // The page edge: the row 0, the left column and the face of the tab.
    const fills = page_edge_fills(61, 104, rows, 1);
    try testing.expectEqual(Fill{ .part = .highlight, .x = 61, .y = 0, .width = 1, .height = 1 }, fills[0]);
    try testing.expectEqual(Fill{ .part = .face, .x = 62, .y = 0, .width = 101, .height = 1 }, fills[1]);
    // The top side changes nothing.
    const top: Rows = .{ .top = 3, .band_top = 4, .edge = 22, .bottom = 23 };
    try testing.expectEqual(decoration.Rect{ .x = 1, .y = 2, .width = 3, .height = 4 }, top.at_side(.{ .x = 1, .y = 2, .width = 3, .height = 4 }));
}

test "tab_at: the active tab is above its neighbors" {
    const places = [_]Place{ .{ .x = 63, .width = 100 }, .{ .x = 163, .width = 50 }, .{ .x = 213, .width = 80 } };
    // The grown sides of the active tab 1 cover the ends of its neighbors.
    try testing.expectEqual(@as(?usize, 1), tab_at(&places, 1, 2, 161));
    try testing.expectEqual(@as(?usize, 1), tab_at(&places, 1, 2, 214));
    try testing.expectEqual(@as(?usize, 0), tab_at(&places, 1, 2, 160));
    try testing.expectEqual(@as(?usize, 2), tab_at(&places, 1, 2, 215));
    try testing.expectEqual(@as(?usize, 0), tab_at(&places, 2, 2, 63));
    try testing.expectEqual(@as(?usize, null), tab_at(&places, 2, 2, 62));
    try testing.expectEqual(@as(?usize, null), tab_at(&places, 2, 2, 295));
    // An active index out of range: only the places.
    try testing.expectEqual(@as(?usize, 2), tab_at(&places, 9, 2, 292));
}

test "drop_index: the count of tabs with their center before x" {
    const places = [_]Place{ .{ .x = 63, .width = 100 }, .{ .x = 163, .width = 50 }, .{ .x = 213, .width = 80 } };
    try testing.expectEqual(@as(usize, 0), drop_index(&places, 0));
    try testing.expectEqual(@as(usize, 0), drop_index(&places, 113));
    try testing.expectEqual(@as(usize, 1), drop_index(&places, 114));
    try testing.expectEqual(@as(usize, 2), drop_index(&places, 200));
    try testing.expectEqual(@as(usize, 3), drop_index(&places, 300));
    // The mark at the left end of the tab, or after the last tab.
    try testing.expectEqual(@as(i32, 163), drop_mark_x(&places, 1, 0));
    try testing.expectEqual(@as(i32, 162), drop_mark_x(&places, 1, 2));
    try testing.expectEqual(@as(i32, 293), drop_mark_x(&places, 3, 0));
}

test "close_rect: at the right end of the active tab, centered on the inactive tabs" {
    const rows: Rows = .{ .top = 3, .band_top = 4, .edge = 22, .bottom = 23 };
    const r = close_rect(.{ .x = 63, .width = 100 }, 1, 3, rows);
    try testing.expectEqual(decoration.Rect{ .x = 63 + 100 - 3 - 16, .y = 4 + 2, .width = 16, .height = 14 }, r);
    // At scale 2, the button has twice the pixels.
    const r2 = close_rect(.{ .x = 126, .width = 200 }, 2, 6, .{ .top = 6, .band_top = 8, .edge = 44, .bottom = 46 });
    try testing.expectEqual(decoration.Rect{ .x = 126 + 200 - 6 - 32, .y = 8 + 4, .width = 32, .height = 28 }, r2);
}

test "tag_rect: the same margin on the four sides, at least the text" {
    // A caption of 22 rows: 4 above, 4 below, the text of 12 rows centered
    // in the 14 rows of the badge.
    try testing.expectEqual(decoration.Rect{ .x = 4, .y = 4, .width = 24 + 8, .height = 14 }, tag_rect(4, 22, 4, 24, 4, 12));
    // A bar of 14 rows: the margin shrinks to 1, the badge has the text.
    try testing.expectEqual(decoration.Rect{ .x = 4, .y = 1, .width = 32, .height = 12 }, tag_rect(4, 14, 4, 24, 4, 12));
    // A bar lower than the text: no margin.
    try testing.expectEqual(decoration.Rect{ .x = 4, .y = 0, .width = 32, .height = 10 }, tag_rect(4, 10, 4, 24, 4, 12));
}

/// The pixels of a tab of `w` × `h` from its fills, one character for a
/// pixel: `.` the background, `F` the face, `W` the highlight, `S` the
/// shadow, `K` the frame.
fn paint(comptime w: usize, comptime h: usize, fills: []const Fill) [h][w]u8 {
    var grid: [h][w]u8 = undefined;
    for (&grid) |*row| @memset(row, '.');
    for (fills) |f| {
        if (f.width <= 0 or f.height <= 0) continue;
        var y: i32 = f.y;
        while (y < f.y + f.height) : (y += 1) {
            var x: i32 = f.x;
            while (x < f.x + f.width) : (x += 1) {
                grid[@intCast(y)][@intCast(x)] = switch (f.part) {
                    .face => 'F',
                    .highlight => 'W',
                    .shadow => 'S',
                    .frame => 'K',
                };
            }
        }
    }
    return grid;
}

test "bevel_fills: the pixels of a tab, a raised button with square corners" {
    // The highlight along the top up to the frame column and down the left,
    // the shadow column below the highlight row, the frame column to the
    // top corner, and no line at the bottom.
    const grid = paint(12, 5, &bevel_fills(12, 5, 1, .top));
    const expected = [_]*const [12]u8{
        "WWWWWWWWWWWK",
        "WFFFFFFFFFSK",
        "WFFFFFFFFFSK",
        "WFFFFFFFFFSK",
        "WFFFFFFFFFSK",
    };
    for (expected, grid) |want, row| try testing.expectEqualStrings(want, &row);
}

test "bevel_fills: a tab below the page hangs from it, the shadow and the frame at its bottom" {
    // The dark side of the raised button at the bottom: the shadow row
    // inside the frame row and the frame column, the frame row over the
    // whole width, the highlight down the left to the frame row.
    const grid = paint(12, 6, &bevel_fills(12, 6, 1, .bottom));
    const expected = [_]*const [12]u8{
        "WFFFFFFFFFSK",
        "WFFFFFFFFFSK",
        "WFFFFFFFFFSK",
        "WFFFFFFFFFSK",
        "WSSSSSSSSSSK",
        "KKKKKKKKKKKK",
    };
    for (expected, grid) |want, row| try testing.expectEqualStrings(want, &row);
}

test "bevel_fills: at scale 2 each pixel is a square of 2" {
    const grid = paint(12, 8, &bevel_fills(12, 8, 2, .top));
    const expected = [_]*const [12]u8{
        "WWWWWWWWWWKK",
        "WWWWWWWWWWKK",
        "WWFFFFFFSSKK",
        "WWFFFFFFSSKK",
        "WWFFFFFFSSKK",
        "WWFFFFFFSSKK",
        "WWFFFFFFSSKK",
        "WWFFFFFFSSKK",
    };
    for (expected, grid) |want, row| try testing.expectEqualStrings(want, &row);
}

test "page_edge_fills: the face and the left edge of the active tab go through the page edge" {
    // The tab is at x = 2 with a width of 12; the page edge is the row 5.
    const rows: Rows = .{ .top = 0, .band_top = 1, .edge = 5, .bottom = 6 };
    var fills: [8]Fill = undefined;
    @memcpy(fills[0..6], &bevel_fills(12, 5, 1, .top));
    for (fills[0..6]) |*f| f.x += 2;
    @memcpy(fills[6..8], &page_edge_fills(2, 12, rows, 1));
    const grid = paint(16, 6, &fills);
    // The shadow and the frame columns stop above the edge; the columns
    // under them stay for the highlight line of the page.
    try testing.expectEqualStrings("..WFFFFFFFFF....", &grid[5]);
    try testing.expectEqualStrings("..WFFFFFFFFFSK..", &grid[4]);
}

test "lighter: nearer to white, the alpha stays" {
    try testing.expectEqual(@as(u32, 0xffffffff), lighter(0xffffffff, 20));
    try testing.expectEqual(@as(u32, 0x333333ff), lighter(0x000000ff, 20));
    try testing.expectEqual(@as(u32, 0x33999980), lighter(0x00808080, 20));
    try testing.expectEqual(@as(u32, 0x008080ff), lighter(0x008080ff, 0));
}

test "dimmed: the face over the caption, then nearer to its gray; the alpha stays" {
    // Opaque and not desaturated: the face. Transparent: the caption.
    try testing.expectEqual(@as(u32, 0xc0c0c0ff), dimmed(0xc0c0c0ff, 0x0a246aff, 100, 0));
    try testing.expectEqual(@as(u32, 0x0a246aff), dimmed(0xc0c0c0ff, 0x0a246aff, 0, 0));
    // 70 % of the face over the dark blue of the caption: 10 + 182 * 0.7,
    // 36 + 156 * 0.7, 106 + 86 * 0.7 (rounded down).
    try testing.expectEqual(@as(u32, 0x8991a6ff), dimmed(0xc0c0c0ff, 0x0a246aff, 70, 0));
    // Then half of the way to its gray, the luma 145: (141, 145, 155).
    try testing.expectEqual(@as(u32, 0x8d919bff), dimmed(0xc0c0c0ff, 0x0a246aff, 70, 50));
    // All of the way: the gray in each channel.
    try testing.expectEqual(@as(u32, 0x919191ff), dimmed(0xc0c0c0ff, 0x0a246aff, 70, 100));
    // A gray face over the same gray stays. The alpha of the face stays.
    try testing.expectEqual(@as(u32, 0xc0c0c0ff), dimmed(0xc0c0c0ff, 0xc0c0c0ff, 70, 50));
    try testing.expectEqual(@as(u32, 0x8d919b80), dimmed(0xc0c0c080, 0x0a246aff, 70, 50));
    // The values of kwm: an inactive tab is darker than the face over a
    // dark caption, and lighter under the pointer, but below the face.
    const dim = dimmed(0xc0c0c0ff, 0x0a246aff, dim_opacity_percent, dim_desaturate_percent);
    try testing.expectEqual(@as(u32, 0x495a88ff), dim);
    try testing.expectEqual(@as(u32, 0x6d7b9fff), lighter(dim, hover_percent));
}

const Measure = struct {
    /// The width of a character, and of the ellipsis.
    char: i32,
    fn width(self: Measure, text: []const u8, ellipsis: bool) i32 {
        const n: i32 = @intCast(std.unicode.utf8CountCodepoints(text) catch text.len);
        return self.char * (n + @as(i32, if (ellipsis) 1 else 0));
    }
};

test "fit: the whole text, or a cut with the ellipsis" {
    const m: Measure = .{ .char = 6 };
    try testing.expectEqual(@as(usize, 4), fit(m, "htop", 24, Measure.width));
    try testing.expectEqual(@as(usize, 4), fit(m, "htop", 100, Measure.width));
    // 10 characters in 60 pixels: 9 with the ellipsis.
    try testing.expectEqual(@as(usize, 9), fit(m, "Workspace ~/code/kwm", 60, Measure.width));
    // The space before the ellipsis goes: "Workspace" is 9 characters, and
    // "Workspace " with the ellipsis would be 11.
    try testing.expectEqual(@as(usize, 9), fit(m, "Workspace ~/code/kwm", 62, Measure.width));
    try testing.expectEqual(@as(usize, 0), fit(m, "htop", 5, Measure.width));
}

test "fit: the cut is at the start of a code point" {
    const m: Measure = .{ .char = 6 };
    // "a—b": the dash is 3 bytes. 2 characters with the ellipsis: "a—".
    try testing.expectEqual(@as(usize, 4), fit(m, "a—bcd", 18, Measure.width));
    try testing.expectEqual(@as(usize, 1), fit(m, "a—bcd", 12, Measure.width));
}
