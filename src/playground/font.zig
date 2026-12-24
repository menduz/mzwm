//! The fonts of the playground. kwm draws its text with fcft; in the
//! browser, the page gives the glyphs: the bitmaps of the Terminus fonts of
//! assets.js (gen-assets.sh), or a font of the browser for another family.
//! A `Source` opens a font of a pixel size and gives its glyphs, one by one;
//! a `Font` keeps them. The tests use `TestSource`, a font of blocks.

const std = @import("std");
const testing = std.testing;
const Allocator = std.mem.Allocator;


/// A glyph: the advance, the left bearing, the ascent (the rows above the
/// baseline), the size of the bitmap, and the alpha of each pixel.
pub const Glyph = struct {
    adv: i32,
    lb: i32,
    asc: i32,
    w: i32,
    h: i32,
    alpha: []const u8,
};


pub const Metrics = struct {
    /// The id of the font at the source.
    id: u32,
    ascent: i32,
    descent: i32,
};


/// Where the glyphs come from.
pub const Source = struct {
    context: *anyopaque,
    /// A font of `px` pixels, bold or not, of the family `family`. null: no
    /// font.
    open: *const fn (context: *anyopaque, px: i32, bold: bool, family: []const u8) ?Metrics,
    /// The glyph `cp` of the font `id`, with its alpha in memory of `gpa`.
    /// null: the font has no such glyph.
    glyph: *const fn (context: *anyopaque, id: u32, cp: u21, gpa: Allocator) ?Glyph,
};


/// The pixel size of the font of the bar for `points` points at `scale`
/// (120ths): fcft loads "<family>:size=<points>" at 96 x scale / 120 DPI
/// (render/font.zig of kwm).
pub fn px_of(points: i32, scale: u32) i32 {
    const n: i64 = @as(i64, points) * 96 * @as(i64, scale);
    return @intCast(@divFloor(n + 4320, 8640));
}


pub const Font = struct {
    gpa: Allocator,
    source: Source,
    metrics: Metrics,
    px: i32,
    bold: bool,
    /// The glyphs by code point; null: the font has none.
    glyphs: std.AutoHashMapUnmanaged(u21, ?Glyph) = .empty,

    pub fn deinit(self: *Font) void {
        var it = self.glyphs.valueIterator();
        while (it.next()) |g| if (g.*) |value| self.gpa.free(value.alpha);
        self.glyphs.deinit(self.gpa);
    }

    pub fn height(self: *const Font) i32 {
        return self.metrics.ascent + self.metrics.descent;
    }

    pub fn ascent(self: *const Font) i32 {
        return self.metrics.ascent;
    }

    /// The glyph of `cp`: of the font, else of U+FFFD, else of "?".
    pub fn glyph(self: *Font, cp: u21) ?Glyph {
        if (self.lookup(cp)) |g| return g;
        if (cp != 0xfffd) if (self.lookup(0xfffd)) |g| return g;
        if (cp != '?') return self.lookup('?');
        return null;
    }

    fn lookup(self: *Font, cp: u21) ?Glyph {
        if (self.glyphs.get(cp)) |g| return g;
        const g = self.source.glyph(self.source.context, self.metrics.id, cp, self.gpa);
        self.glyphs.put(self.gpa, cp, g) catch {
            if (g) |value| self.gpa.free(value.alpha);
            return null;
        };
        return g;
    }

    /// The width of `str`: the advances of its glyphs.
    pub fn text_width(self: *Font, str: []const u8) i32 {
        var w: i32 = 0;
        var it = (std.unicode.Utf8View.init(str) catch return 0).iterator();
        while (it.nextCodepoint()) |cp| {
            if (self.glyph(cp)) |g| w += g.adv;
        }
        return w;
    }
};


/// The fonts in use, by size and weight.
pub const Fonts = struct {
    gpa: Allocator,
    source: Source,
    list: std.ArrayListUnmanaged(*Font) = .empty,

    pub fn init(gpa: Allocator, source: Source) Fonts {
        return .{ .gpa = gpa, .source = source };
    }

    pub fn deinit(self: *Fonts) void {
        for (self.list.items) |f| {
            f.deinit();
            self.gpa.destroy(f);
        }
        self.list.deinit(self.gpa);
    }

    /// The source changes (a new page): the fonts go.
    pub fn reset(self: *Fonts, source: Source) void {
        self.deinit();
        self.* = .init(self.gpa, source);
    }

    /// The font of `px` pixels, bold or not. error.NoFont: the source has
    /// none.
    pub fn get(self: *Fonts, px: i32, bold: bool, family: []const u8) !*Font {
        for (self.list.items) |f| if (f.px == px and f.bold == bold) return f;
        const metrics = self.source.open(self.source.context, px, bold, family) orelse return error.NoFont;
        const f = try self.gpa.create(Font);
        errdefer self.gpa.destroy(f);
        f.* = .{ .gpa = self.gpa, .source = self.source, .metrics = metrics, .px = px, .bold = bold };
        try self.list.append(self.gpa, f);
        return f;
    }
};


/// A font for the tests: each glyph is a block of `w` x `h` pixels, with
/// the ascent `asc`; a bold font is one pixel wider. "\u{fffd}" and the
/// control characters have no glyph.
pub const TestSource = struct {
    w: i32 = 6,
    h: i32 = 12,
    asc: i32 = 10,

    pub fn source(self: *TestSource) Source {
        return .{ .context = @ptrCast(self), .open = open, .glyph = glyph };
    }

    fn open(context: *anyopaque, px: i32, bold: bool, family: []const u8) ?Metrics {
        const self: *TestSource = @ptrCast(@alignCast(context));
        _ = px;
        _ = family;
        return .{ .id = if (bold) 1 else 0, .ascent = self.asc, .descent = self.h - self.asc };
    }

    fn glyph(context: *anyopaque, id: u32, cp: u21, gpa: Allocator) ?Glyph {
        const self: *TestSource = @ptrCast(@alignCast(context));
        if (cp < 32 or cp == 0xfffd) return null;
        const w = self.w + @as(i32, @intCast(id));
        const alpha = gpa.alloc(u8, @intCast(w * self.h)) catch return null;
        @memset(alpha, 255);
        return .{ .adv = w, .lb = 0, .asc = self.asc, .w = w, .h = self.h, .alpha = alpha };
    }
};


test "px_of: the pixel size at the DPI of the scale" {
    // 9 points at 96 DPI: 12 pixels; at a scale of 2: 24; at 1.5: 18.
    try testing.expectEqual(@as(i32, 12), px_of(9, 120));
    try testing.expectEqual(@as(i32, 24), px_of(9, 240));
    try testing.expectEqual(@as(i32, 18), px_of(9, 180));
    // 10 points: 13.33, thus 13.
    try testing.expectEqual(@as(i32, 13), px_of(10, 120));
}

test "Fonts: one font per size and weight, the glyphs cached, the width of a text" {
    var ts: TestSource = .{};
    var fonts: Fonts = .init(testing.allocator, ts.source());
    defer fonts.deinit();
    const f = try fonts.get(12, false, "Terminus");
    const b = try fonts.get(12, true, "Terminus");
    try testing.expect(f != b);
    try testing.expectEqual(f, try fonts.get(12, false, "Terminus"));
    try testing.expectEqual(@as(i32, 12), f.height());
    try testing.expectEqual(@as(i32, 10), f.ascent());
    try testing.expectEqual(@as(i32, 18), f.text_width("abc"));
    try testing.expectEqual(@as(i32, 21), b.text_width("abc"));
    // A code point of two bytes counts one glyph; a control character has
    // the glyph of "?".
    try testing.expectEqual(@as(i32, 12), f.text_width("a…"));
    try testing.expectEqual(@as(i32, 6), f.text_width("\x01"));
    // a, b, c, the ellipsis, the control character, U+FFFD and "?".
    try testing.expectEqual(@as(usize, 7), f.glyphs.count());
}
