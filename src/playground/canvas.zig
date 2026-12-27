//! The canvas of the playground: the pixels of the screen (RGBA, as the
//! ImageData of a browser), with the functions that tab_row.zig lists (a
//! fill, a text, the clip), and the parts of kwm at each place for the
//! inspector and the pointer (`regions`). The drawing files of kwm draw on
//! it as on pixman_canvas.zig.
//!
//! A surface (`begin_surface`) is a part of the screen with its own origin,
//! as a surface of Wayland: the fills, the texts and the regions in it are
//! relative to it, and stay in it.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

const font_zig = @import("font.zig");
const scene = @import("scene.zig");


pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn contains(r: Rect, x: i32, y: i32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h;
    }

    pub fn intersect(a: Rect, b: Rect) Rect {
        const x0 = @max(a.x, b.x);
        const y0 = @max(a.y, b.y);
        const x1 = @min(a.x + a.w, b.x + b.w);
        const y1 = @min(a.y + a.h, b.y + b.h);
        return .{ .x = x0, .y = y0, .w = @max(0, x1 - x0), .h = @max(0, y1 - y0) };
    }
};


/// What the pointer finds in a region.
pub const Hit = struct {
    /// `widget`: a widget of a client (a stand-in for an object of the
    /// accessibility bus, KH9); the pointer goes through it to the client.
    pub const Kind = enum { window, client, titlebar, tag, tab, close, band, button, widget };

    kind: Kind,
    /// The id of the window of the scene; 0: none.
    win: u32 = 0,
    /// The id of the pane; 0: none.
    pane: u32 = 0,
    /// The index of the tab, for a tab and its close button.
    tab: ?usize = null,
    /// The tab shows a cut title (a tooltip gives the whole).
    truncated: bool = false,
    /// The id of a button that a click presses, for example "w0" (the
    /// close button of the window 0) or "n1a2" (the action 2 of the
    /// notification 1).
    press: ?[]const u8 = null,
    /// The band between two panes: the id of the split, its layout, and
    /// the place of the split in logical pixels.
    band: ?Band = null,

    pub const Band = struct {
        split: u32,
        layout: scene.Layout,
        box: Rect,
    };
};


/// A part of the screen, for the inspector (`label`) and the pointer
/// (`hit`). Physical pixels of the screen.
pub const Region = struct {
    label: []const u8,
    rect: Rect,
    hit: ?Hit,
};


/// A row of tabs of a host window, for the drops: the place of the row on
/// the screen, the rows of the tabs (`band_y0` to `band_y1`), and the left
/// end, the right end and the center of each tab.
pub const TabBar = struct {
    win: u32,
    pane: u32,
    rect: Rect,
    band_y0: i32,
    band_y1: i32,
    gap: i32,
    lefts: []const i32,
    rights: []const i32,
    centers: []const i32,
};


const Saved = struct {
    ox: i32,
    oy: i32,
    clips: usize,
    path: usize,
};


pub const Canvas = struct {
    /// The memory of the frame: the labels, the regions and the tab bars go
    /// with the frame.
    frame: Allocator,
    width: i32,
    height: i32,
    /// The pixels, R G B A in memory.
    pixels: []u32,
    /// The font of `text`.
    font: *font_zig.Font,

    ox: i32 = 0,
    oy: i32 = 0,
    /// The clips, in screen coordinates; the last one is the current one.
    clips: std.ArrayListUnmanaged(Rect) = .empty,
    path: std.ArrayListUnmanaged([]const u8) = .empty,
    saved: std.ArrayListUnmanaged(Saved) = .empty,
    regions: std.ArrayListUnmanaged(Region) = .empty,
    tabbars: std.ArrayListUnmanaged(TabBar) = .empty,

    pub fn init(frame: Allocator, width: i32, height: i32, font: *font_zig.Font) !Canvas {
        const pixels = try frame.alloc(u32, @intCast(@max(0, width) * @max(0, height)));
        @memset(pixels, 0);
        return .{ .frame = frame, .width = width, .height = height, .pixels = pixels, .font = font };
    }

    // The surfaces.

    /// The place of a rectangle of the surface on the screen.
    pub fn abs(self: *const Canvas, x: i32, y: i32, w: i32, h: i32) Rect {
        return .{ .x = self.ox + x, .y = self.oy + y, .w = w, .h = h };
    }

    /// The current clip.
    fn clip(self: *const Canvas) Rect {
        if (self.clips.items.len > 0) return self.clips.items[self.clips.items.len - 1];
        return .{ .x = 0, .y = 0, .w = self.width, .h = self.height };
    }

    /// Draw a surface at (`x`, `y`) of the screen, `w` x `h`: the next draws
    /// are relative to it and stay in it, until `end_surface`. `hit`: what
    /// the pointer finds in it.
    pub fn begin_surface(self: *Canvas, name: []const u8, x: i32, y: i32, w: i32, h: i32, hit: ?Hit) void {
        self.saved.append(self.frame, .{ .ox = self.ox, .oy = self.oy, .clips = self.clips.items.len, .path = self.path.items.len }) catch return;
        self.ox = x;
        self.oy = y;
        const r = self.clip().intersect(.{ .x = x, .y = y, .w = w, .h = h });
        self.clips.append(self.frame, r) catch {};
        self.path.append(self.frame, name) catch {};
        self.region(null, 0, 0, w, h, hit);
    }

    pub fn end_surface(self: *Canvas) void {
        const s = self.saved.pop() orelse return;
        self.ox = s.ox;
        self.oy = s.oy;
        self.clips.shrinkRetainingCapacity(s.clips);
        self.path.shrinkRetainingCapacity(s.path);
    }

    /// The next draws stay in the rectangle of the surface, until
    /// `pop_clip`.
    pub fn push_clip(self: *Canvas, x: i32, y: i32, w: i32, h: i32) void {
        const r = self.clip().intersect(.{ .x = self.ox + x, .y = self.oy + y, .w = @max(0, w), .h = @max(0, h) });
        self.clips.append(self.frame, r) catch {};
    }

    pub fn pop_clip(self: *Canvas) void {
        _ = self.clips.pop();
    }

    /// A part of the surface: `name` for the inspector (null: the name of
    /// the surface), `hit` for the pointer.
    pub fn region(self: *Canvas, name: ?[]const u8, x: i32, y: i32, w: i32, h: i32, hit: ?Hit) void {
        if (w <= 0 or h <= 0) return;
        const label = self.label_of(name) catch return;
        self.regions.append(self.frame, .{ .label = label, .rect = self.abs(x, y, w, h), .hit = hit }) catch {};
    }

    fn label_of(self: *Canvas, name: ?[]const u8) ![]const u8 {
        var parts: std.ArrayListUnmanaged([]const u8) = .empty;
        defer parts.deinit(self.frame);
        try parts.appendSlice(self.frame, self.path.items);
        if (name) |n| try parts.append(self.frame, n);
        return mem.join(self.frame, " › ", parts.items);
    }

    /// The regions at (`x`, `y`) of the screen, from the top of the stack.
    pub fn regions_at(self: *const Canvas, x: i32, y: i32, out: *std.ArrayListUnmanaged(*const Region), gpa: Allocator) !void {
        var i = self.regions.items.len;
        while (i > 0) {
            i -= 1;
            const r = &self.regions.items[i];
            if (r.rect.contains(x, y)) try out.append(gpa, r);
        }
    }

    /// The top region with a hit at (`x`, `y`) of the screen.
    pub fn hit_at(self: *const Canvas, x: i32, y: i32) ?*const Region {
        var i = self.regions.items.len;
        while (i > 0) {
            i -= 1;
            const r = &self.regions.items[i];
            if (r.hit != null and r.hit.?.kind != .widget and r.rect.contains(x, y)) return r;
        }
        return null;
    }

    pub fn tabbar_of(self: *const Canvas, win: u32, pane: ?u32) ?*const TabBar {
        for (self.tabbars.items) |*tb| {
            if (tb.win == win and (pane == null or tb.pane == pane.?)) return tb;
        }
        return null;
    }

    // The pixels.

    /// 0xRRGGBBAA to a pixel in memory: R G B A.
    pub fn pixel_of(c: u32) u32 {
        return ((c & 0xff) << 24) | (((c >> 8) & 0xff) << 16) | (((c >> 16) & 0xff) << 8) | (c >> 24);
    }

    /// The color 0xRRGGBBAA at (`x`, `y`) of the screen.
    pub fn color_at(self: *const Canvas, x: i32, y: i32) u32 {
        if (x < 0 or y < 0 or x >= self.width or y >= self.height) return 0;
        const p = self.pixels[@intCast(y * self.width + x)];
        return ((p & 0xff) << 24) | (((p >> 8) & 0xff) << 16) | (((p >> 16) & 0xff) << 8) | (p >> 24);
    }

    fn blend(self: *Canvas, i: usize, c: u32, a: u32) void {
        const d = self.pixels[i];
        const r = (c >> 24) & 0xff;
        const g = (c >> 16) & 0xff;
        const b = (c >> 8) & 0xff;
        const dr = d & 0xff;
        const dg = (d >> 8) & 0xff;
        const db = (d >> 16) & 0xff;
        const mix = struct {
            fn f(s: u32, dst: u32, alpha: u32) u32 {
                return @divFloor(s * alpha + dst * (255 - alpha) + 127, 255);
            }
        }.f;
        self.pixels[i] = 0xff000000 | (mix(b, db, a) << 16) | (mix(g, dg, a) << 8) | mix(r, dr, a);
    }

    /// Fill a rectangle of the surface with the color `c` (0xRRGGBBAA), over
    /// the pixels below it.
    pub fn fill(self: *Canvas, x: i32, y: i32, w: i32, h: i32, c: u32) void {
        const a = c & 0xff;
        if (a == 0 or w <= 0 or h <= 0) return;
        const r = self.clip().intersect(.{ .x = self.ox + x, .y = self.oy + y, .w = w, .h = h });
        if (r.w <= 0 or r.h <= 0) return;
        const stride: usize = @intCast(self.width);
        var row: usize = @intCast(r.y);
        const end: usize = @intCast(r.y + r.h);
        if (a == 255) {
            const v = pixel_of(c);
            while (row < end) : (row += 1) @memset(self.pixels[row * stride + @as(usize, @intCast(r.x)) ..][0..@intCast(r.w)], v);
            return;
        }
        while (row < end) : (row += 1) {
            var col: usize = @intCast(r.x);
            const col_end: usize = @intCast(r.x + r.w);
            while (col < col_end) : (col += 1) self.blend(row * stride + col, c, a);
        }
    }

    /// Draw `str` with its top at `y` of the surface in the color `c`
    /// (render_text of font.zig of kwm). Returns its width.
    pub fn text(self: *Canvas, str: []const u8, x: i32, y: i32, c: u32) i32 {
        const font = self.font;
        const clip_ = self.clip();
        var offset: i32 = 0;
        var it = (std.unicode.Utf8View.init(str) catch return 0).iterator();
        while (it.nextCodepoint()) |cp| {
            const g = font.glyph(cp) orelse continue;
            const gx = self.ox + x + offset + g.lb;
            const gy = self.oy + y + font.ascent() - g.asc;
            var row: i32 = 0;
            while (row < g.h) : (row += 1) {
                const sy = gy + row;
                if (sy < clip_.y or sy >= clip_.y + clip_.h) continue;
                var col: i32 = 0;
                while (col < g.w) : (col += 1) {
                    const sx = gx + col;
                    if (sx < clip_.x or sx >= clip_.x + clip_.w) continue;
                    const a = g.alpha[@intCast(row * g.w + col)];
                    if (a == 0) continue;
                    const i: usize = @intCast(sy * self.width + sx);
                    if (a == 255) self.pixels[i] = pixel_of(c) else self.blend(i, c, a);
                }
            }
            offset += g.adv;
        }
        return offset;
    }

    pub fn text_width(self: *Canvas, str: []const u8) i32 {
        return self.font.text_width(str);
    }

    pub fn font_height(self: *Canvas) i32 {
        return self.font.height();
    }

    /// The icon of a program: the icon themes are not in the playground,
    /// thus a placeholder in the color `c`. Always true.
    pub fn icon(self: *Canvas, app_id: []const u8, x: i32, y: i32, size: i32, c: u32) bool {
        _ = app_id;
        self.icon_placeholder(x, y, size, c, false);
        return true;
    }

    /// A placeholder icon: a frame with a thick top, `filled` with white
    /// (the icon of a notification).
    pub fn icon_placeholder(self: *Canvas, x: i32, y: i32, size: i32, c: u32, filled: bool) void {
        const u = @max(1, @divFloor(size, 16));
        const m = u;
        self.region("icon (a placeholder)", x, y, size, size, null);
        if (filled) self.fill(x + m, y + m, size - 2 * m, size - 2 * m, 0xffffffff);
        self.fill(x + m, y + m, size - 2 * m, 3 * u, c);
        self.fill(x + m, y + size - m - u, size - 2 * m, u, c);
        self.fill(x + m, y + m, u, size - 2 * m, c);
        self.fill(x + size - m - u, y + m, u, size - 2 * m, c);
    }
};


// The tests.

test "fill: the color, the alpha, the clip and the surfaces" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var ts: font_zig.TestSource = .{};
    var fonts: font_zig.Fonts = .init(testing.allocator, ts.source());
    defer fonts.deinit();
    var c = try Canvas.init(arena.allocator(), 20, 10, try fonts.get(12, false, ""));
    c.fill(0, 0, 20, 10, 0x102030ff);
    try testing.expectEqual(@as(u32, 0x102030ff), c.color_at(0, 0));
    try testing.expectEqual(@as(u32, 0x102030ff), c.color_at(19, 9));
    try testing.expectEqual(@as(u32, 0), c.color_at(20, 0));
    // Half transparent white: the middle.
    c.fill(0, 0, 1, 1, 0xffffff80);
    try testing.expectEqual(@as(u32, 0x889098ff), c.color_at(0, 0));
    // A surface at (5, 5): the fill is relative and stays in it.
    c.begin_surface("box", 5, 5, 4, 4, null);
    c.fill(-2, -2, 10, 10, 0xff0000ff);
    try testing.expectEqual(@as(u32, 0xff0000ff), c.color_at(5, 5));
    try testing.expectEqual(@as(u32, 0xff0000ff), c.color_at(8, 8));
    try testing.expectEqual(@as(u32, 0x102030ff), c.color_at(4, 5));
    try testing.expectEqual(@as(u32, 0x102030ff), c.color_at(9, 9));
    // A clip inside the surface.
    c.push_clip(1, 1, 2, 2);
    c.fill(0, 0, 4, 4, 0x00ff00ff);
    try testing.expectEqual(@as(u32, 0xff0000ff), c.color_at(5, 5));
    try testing.expectEqual(@as(u32, 0x00ff00ff), c.color_at(6, 6));
    try testing.expectEqual(@as(u32, 0xff0000ff), c.color_at(8, 8));
    c.pop_clip();
    c.region("mark", 1, 1, 1, 1, .{ .kind = .tag, .win = 7 });
    c.end_surface();
    try testing.expectEqual(@as(i32, 0), c.ox);
    try testing.expectEqual(@as(usize, 0), c.clips.items.len);
    // The regions: the surface, then the mark, both on the screen.
    try testing.expectEqual(@as(usize, 2), c.regions.items.len);
    try testing.expectEqualStrings("box", c.regions.items[0].label);
    try testing.expectEqualStrings("box › mark", c.regions.items[1].label);
    try testing.expectEqual(Rect{ .x = 6, .y = 6, .w = 1, .h = 1 }, c.regions.items[1].rect);
    try testing.expectEqual(@as(u32, 7), c.hit_at(6, 6).?.hit.?.win);
    try testing.expectEqual(@as(?*const Region, null), c.hit_at(5, 5));
    var at: std.ArrayListUnmanaged(*const Region) = .empty;
    defer at.deinit(testing.allocator);
    try c.regions_at(6, 6, &at, testing.allocator);
    try testing.expectEqual(@as(usize, 2), at.items.len);
    try testing.expectEqualStrings("box › mark", at.items[0].label);
}

test "text: the glyphs on the baseline, the width" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var ts: font_zig.TestSource = .{};
    var fonts: font_zig.Fonts = .init(testing.allocator, ts.source());
    defer fonts.deinit();
    var c = try Canvas.init(arena.allocator(), 40, 30, try fonts.get(12, false, ""));
    // "ab": two blocks of 6 x 12 from (2, 3).
    try testing.expectEqual(@as(i32, 12), c.text("ab", 2, 3, 0xffffffff));
    try testing.expectEqual(@as(u32, 0xffffffff), c.color_at(2, 3));
    try testing.expectEqual(@as(u32, 0xffffffff), c.color_at(13, 14));
    try testing.expectEqual(@as(u32, 0), c.color_at(14, 14));
    try testing.expectEqual(@as(u32, 0), c.color_at(2, 15));
    try testing.expectEqual(@as(i32, 12), c.text_width("ab"));
    try testing.expectEqual(@as(i32, 12), c.font_height());
    // The text stays in the clip of the surface.
    c.begin_surface("row", 0, 20, 40, 5, null);
    _ = c.text("a", 0, 0, 0xff0000ff);
    c.end_surface();
    try testing.expectEqual(@as(u32, 0xff0000ff), c.color_at(0, 24));
    try testing.expectEqual(@as(u32, 0), c.color_at(0, 25));
}
