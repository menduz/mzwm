//! The boxes of the keyboard hints, without Wayland objects (KH11): the
//! place of the box of each hint, and its pixels. kwm draws them on the
//! output with pixman_canvas.zig, the playground on canvas.zig.
//!
//! The canvas is `anytype`, with the functions of tab_row.zig:
//!
//!     fill(x, y, w, h, rgba) void
//!     text(str, x, y, rgba) i32         a text with its top at y; its width
//!     text_width(str) i32
//!     font_height() i32
//!
//! A box is over the start of its element: the left part of a tab, the
//! center of another element. It stays inside the output, and moves to the
//! side of a box before it that it covers, so the labels of near elements
//! stay readable. `zig build test` runs the tests below.

const std = @import("std");
const testing = std.testing;

const labels = @import("labels.zig");
const Rect = labels.Rect;


pub const Colors = struct {
    /// The tooltip colors of the theme (TT1, TH2): the face and the text;
    /// the frame has the color of the text.
    bg: u32,
    fg: u32,
    /// The typed keys of the label (KH7).
    typed: u32,
};

/// The typed keys: the text color at half its alpha.
pub fn typed_color(fg: u32) u32 {
    return (fg & 0xffffff00) | ((fg & 0xff) / 2);
}

/// The size of a box for a text of `text_w` pixels: a frame of one unit,
/// and a margin of two units at the sides.
pub fn size(text_w: i32, font_h: i32, unit: i32) struct { w: i32, h: i32 } {
    return .{ .w = text_w + 6 * unit, .h = font_h + 2 * unit };
}

fn overlaps(a: Rect, b: Rect) bool {
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h;
}

fn clamp(r: Rect, area: Rect) Rect {
    var out = r;
    out.x = @max(area.x, @min(r.x, area.x + area.w - r.w));
    out.y = @max(area.y, @min(r.y, area.y + area.h - r.h));
    return out;
}

/// The place of a box of `w` x `h` for the element `e` on `area`, after the
/// boxes `placed`.
pub fn place(e: labels.Element, w: i32, h: i32, unit: i32, area: Rect, placed: []const Rect) Rect {
    const r = e.rect;
    const start: Rect = switch (e.kind) {
        // The left part of the tab, after its icon.
        .tab => .{ .x = r.x + 2 * unit, .y = r.y + @divFloor(r.h - h, 2), .w = w, .h = h },
        else => .{ .x = r.x + @divFloor(r.w - w, 2), .y = r.y + @divFloor(r.h - h, 2), .w = w, .h = h },
    };
    const first = clamp(start, area);
    // The first place that covers no box before it: here, at the right of
    // the box that it covers, below it, or above it.
    var candidate = first;
    var tries: usize = 0;
    while (tries < 8) : (tries += 1) {
        const hit = for (placed) |p| {
            if (overlaps(candidate, p)) break p;
        } else return candidate;
        const options = [_]Rect{
            .{ .x = hit.x + hit.w, .y = candidate.y, .w = w, .h = h },
            .{ .x = candidate.x, .y = hit.y + hit.h, .w = w, .h = h },
            .{ .x = candidate.x, .y = hit.y - h, .w = w, .h = h },
        };
        candidate = for (options) |o| {
            const c = clamp(o, area);
            const free = for (placed) |p| {
                if (overlaps(c, p)) break false;
            } else true;
            if (free) break c;
        } else clamp(options[0], area);
    }
    return first;
}

/// Draw the box with the label `text`; its first `typed` characters are
/// the typed keys.
pub fn draw(canvas: anytype, box: Rect, text: []const u8, typed: usize, colors: Colors, unit: i32) void {
    canvas.fill(box.x, box.y, box.w, box.h, colors.fg);
    canvas.fill(box.x + unit, box.y + unit, box.w - 2 * unit, box.h - 2 * unit, colors.bg);
    const n = @min(typed, text.len);
    var x = box.x + 3 * unit;
    const y = box.y + unit;
    if (n > 0) x += canvas.text(text[0..n], x, y, colors.typed);
    if (n < text.len) _ = canvas.text(text[n..], x, y, colors.fg);
}


// ---------- Tests ----------

/// A canvas of the tests: each character is 6 px wide, a line 10 px high;
/// it keeps the fills and the texts.
const TestCanvas = struct {
    fills: [8]struct { r: Rect, c: u32 } = undefined,
    nfills: usize = 0,
    texts: [8]struct { s: []const u8, x: i32, c: u32 } = undefined,
    ntexts: usize = 0,

    fn fill(self: *TestCanvas, x: i32, y: i32, w: i32, h: i32, c: u32) void {
        self.fills[self.nfills] = .{ .r = .{ .x = x, .y = y, .w = w, .h = h }, .c = c };
        self.nfills += 1;
    }
    fn text(self: *TestCanvas, s: []const u8, x: i32, _: i32, c: u32) i32 {
        self.texts[self.ntexts] = .{ .s = s, .x = x, .c = c };
        self.ntexts += 1;
        return self.text_width(s);
    }
    fn text_width(_: *TestCanvas, s: []const u8) i32 {
        return @intCast(s.len * 6);
    }
    fn font_height(_: *TestCanvas) i32 {
        return 10;
    }
};

const test_area: Rect = .{ .x = 0, .y = 0, .w = 1000, .h = 600 };

test "a box is at the left part of a tab, at the center of another element" {
    const tab: labels.Element = .{ .kind = .tab, .rect = .{ .x = 100, .y = 20, .w = 120, .h = 20 } };
    const b = place(tab, 20, 12, 1, test_area, &.{});
    try testing.expectEqual(Rect{ .x = 102, .y = 24, .w = 20, .h = 12 }, b);
    const button: labels.Element = .{ .kind = .title_button, .rect = .{ .x = 500, .y = 100, .w = 16, .h = 14 } };
    try testing.expectEqual(Rect{ .x = 498, .y = 101, .w = 20, .h = 12 }, place(button, 20, 12, 1, test_area, &.{}));
}

test "a box stays inside the output" {
    const e: labels.Element = .{ .kind = .widget, .rect = .{ .x = 995, .y = -4, .w = 10, .h = 6 } };
    try testing.expectEqual(Rect{ .x = 980, .y = 0, .w = 20, .h = 12 }, place(e, 20, 12, 1, test_area, &.{}));
}

test "a box that covers a box before it goes to its side" {
    const a: labels.Element = .{ .kind = .widget, .rect = .{ .x = 100, .y = 100, .w = 10, .h = 10 } };
    const b: labels.Element = .{ .kind = .widget, .rect = .{ .x = 104, .y = 100, .w = 10, .h = 10 } };
    const pa = place(a, 20, 12, 1, test_area, &.{});
    const pb = place(b, 20, 12, 1, test_area, &.{pa});
    try testing.expect(!overlaps(pa, pb));
    try testing.expectEqual(pa.x + pa.w, pb.x);
}

test "the typed keys of a label are dim, the others have the text color" {
    var c: TestCanvas = .{};
    const colors: Colors = .{ .bg = 0xffffe1ff, .fg = 0x000000ff, .typed = typed_color(0x000000ff) };
    const s = size(c.text_width("VA"), c.font_height(), 1);
    draw(&c, .{ .x = 10, .y = 10, .w = s.w, .h = s.h }, "VA", 1, colors, 1);
    try testing.expectEqual(2, c.nfills);
    try testing.expectEqual(Rect{ .x = 11, .y = 11, .w = s.w - 2, .h = s.h - 2 }, c.fills[1].r);
    try testing.expectEqual(2, c.ntexts);
    try testing.expectEqualStrings("V", c.texts[0].s);
    try testing.expectEqual(0x0000007f, c.texts[0].c);
    try testing.expectEqualStrings("A", c.texts[1].s);
    try testing.expectEqual(c.texts[0].x + 6, c.texts[1].x);
    try testing.expectEqual(0x000000ff, c.texts[1].c);
}
