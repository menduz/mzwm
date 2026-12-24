//! The colors of the look of kwm, without Wayland objects: the 3D edges of a
//! raised border (`Bevel`), the colors of a title bar (`TitleColors`), and
//! how they come from the colors of an xfwm4/themerc (themerc.zig).
//! theme.zig gives them the colors of the GTK theme of the host or of a
//! sandbox; the configuration (config.zig) gives the defaults and the keys.
//! The playground (src/playground/) uses the same functions, so the colors
//! of the browser are the colors of kwm. `zig build test` runs the tests
//! below.

const std = @import("std");
const testing = std.testing;


/// The colors of a raised border. The defaults are those of the classic
/// scheme of Windows 98.
pub const Bevel = struct {
    /// The top and left line of the outer edge.
    face: u32 = 0xc0c0c0ff,
    /// The top and left line of the inner edge.
    highlight: u32 = 0xffffffff,
    /// The bottom and right line of the inner edge.
    shadow: u32 = 0x808080ff,
    /// The bottom and right line of the outer edge.
    frame: u32 = 0x000000ff,
    /// The line of 1 pixel outside the outer edge. Transparent: no outline.
    outline: u32 = 0x00000000,
};


/// The keys of xfwm4/themerc that give the colors of a raised border
/// (`border.raised.gtk_colors` of the configuration). A color that the file
/// does not give comes from the bevel of the configuration.
pub const GtkColorNames = struct {
    face: []const u8 = "active_color_2",
    highlight: []const u8 = "active_hilight_2",
    shadow: []const u8 = "active_shadow_2",
    frame: []const u8 = "active_border_color",
    /// null: the outline comes from the bevel of the configuration.
    focus_outline: ?[]const u8 = "active_color_1",
    unfocus_outline: ?[]const u8 = null,
};


/// The colors of the title bar of win-classic-theme. Refer to decoration.zig
/// and title_bar.zig.
pub const TitleColors = struct {
    /// The caption: a gradient from `start` at the left to `end` at the
    /// right.
    start: u32,
    end: u32,
    text: u32,
    /// The glyph of the close button (ControlText).
    button_text: u32,
};


/// The colors of a raised border from the colors `map` of a themerc (`get`
/// gives the color of a key, or null) with the keys `names`, over the
/// bevel `base` of the configuration. null `names`: only `base`.
pub fn bevel(map: anytype, names: ?GtkColorNames, base: Bevel, focused: bool) Bevel {
    var result = base;
    const keys = names orelse return result;
    result.face = map.get(keys.face) orelse result.face;
    result.highlight = map.get(keys.highlight) orelse result.highlight;
    result.shadow = map.get(keys.shadow) orelse result.shadow;
    result.frame = map.get(keys.frame) orelse result.frame;
    if (if (focused) keys.focus_outline else keys.unfocus_outline) |key| {
        result.outline = map.get(key) orelse result.outline;
    }
    return result;
}


/// The title bar colors from the colors `map` of a themerc (`get` and
/// `contains`). Without a theme, the colors of the Windows Standard scheme.
pub fn title_colors(map: anytype, focused: bool) TitleColors {
    const button_text = map.get("buttons_color") orelse 0x000000ff;
    if (focused) {
        const start = map.get("active_color_1") orelse 0x000080ff;
        return .{
            .start = start,
            // A theme without the gradient color has a caption of one color.
            .end = map.get("active_gradient_color") orelse
                if (map.contains("active_color_1")) start else 0x1084d0ff,
            .text = map.get("active_text_color") orelse 0xffffffff,
            .button_text = button_text,
        };
    }
    const start = map.get("inactive_color_1") orelse 0x808080ff;
    return .{
        .start = start,
        .end = map.get("inactive_gradient_color") orelse start,
        .text = map.get("inactive_text_color") orelse 0xc0c0c0ff,
        .button_text = button_text,
    };
}


// The tests.

const TestMap = std.StringHashMapUnmanaged(u32);

fn test_map(entries: []const struct { []const u8, u32 }) !TestMap {
    var map: TestMap = .empty;
    for (entries) |e| try map.put(testing.allocator, e[0], e[1]);
    return map;
}

test "title_colors: the Windows Standard scheme without a theme" {
    var map: TestMap = .empty;
    defer map.deinit(testing.allocator);
    try testing.expectEqual(TitleColors{ .start = 0x000080ff, .end = 0x1084d0ff, .text = 0xffffffff, .button_text = 0x000000ff }, title_colors(&map, true));
    try testing.expectEqual(TitleColors{ .start = 0x808080ff, .end = 0x808080ff, .text = 0xc0c0c0ff, .button_text = 0x000000ff }, title_colors(&map, false));
}

test "title_colors: the keys of the theme; one color without the gradient key" {
    var map = try test_map(&.{
        .{ "active_color_1", 0x0a246aff }, .{ "active_gradient_color", 0xa6caf0ff }, .{ "active_text_color", 0xffffffff },
        .{ "inactive_color_1", 0x808080ff }, .{ "inactive_text_color", 0xd4d0c8ff }, .{ "buttons_color", 0x000000ff },
    });
    defer map.deinit(testing.allocator);
    try testing.expectEqual(TitleColors{ .start = 0x0a246aff, .end = 0xa6caf0ff, .text = 0xffffffff, .button_text = 0x000000ff }, title_colors(&map, true));
    try testing.expectEqual(TitleColors{ .start = 0x808080ff, .end = 0x808080ff, .text = 0xd4d0c8ff, .button_text = 0x000000ff }, title_colors(&map, false));
    // A theme with active_color_1 and no gradient color: a caption of one color.
    _ = map.remove("active_gradient_color");
    try testing.expectEqual(@as(u32, 0x0a246aff), title_colors(&map, true).end);
}

test "bevel: the colors of the theme over the bevel of the configuration" {
    var map = try test_map(&.{
        .{ "active_color_2", 0xd4d0c8ff }, .{ "active_hilight_2", 0xffffffff }, .{ "active_shadow_2", 0x808080ff },
        .{ "active_border_color", 0x404040ff }, .{ "active_color_1", 0x0a246aff },
    });
    defer map.deinit(testing.allocator);
    const base: Bevel = .{ .outline = 0x000080ff };
    try testing.expectEqual(Bevel{ .face = 0xd4d0c8ff, .highlight = 0xffffffff, .shadow = 0x808080ff, .frame = 0x404040ff, .outline = 0x0a246aff }, bevel(&map, .{}, base, true));
    // Without the focus, the outline key is null: the outline of the base.
    try testing.expectEqual(@as(u32, 0), bevel(&map, .{}, .{}, false).outline);
    // Without keys: the base.
    try testing.expectEqual(base, bevel(&map, null, base, true));
    // A key that the theme does not give: the base.
    _ = map.remove("active_border_color");
    try testing.expectEqual(@as(u32, 0x000000ff), bevel(&map, .{}, base, true).frame);
}
