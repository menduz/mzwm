//! The GTK themes of the playground, by name: the colors of their
//! xfwm4/themerc, read with themerc.zig as theme.zig reads them in kwm. The
//! page gives the text of each theme (assets.js: the themes of the host,
//! made by gen-assets.sh), with the lines of the theme editor after it (the
//! last line of a key wins, as in theme.zig). Without assets.js, the two
//! themes of the public win98/ repository below. `zig build test` runs the
//! tests below.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

const themerc = @import("../kwm/themerc.zig");


/// The colors of a theme, by key, as 0xRRGGBBAA (theme.Colors in kwm).
pub const Colors = std.StringHashMapUnmanaged(u32);

/// A theme without colors: the defaults of palette.zig.
pub const none: Colors = .empty;


pub const Themes = struct {
    gpa: Allocator,
    map: std.StringHashMapUnmanaged(Colors) = .empty,
    /// The names, in the order of `set`.
    names: std.ArrayListUnmanaged([]const u8) = .empty,

    pub fn init(gpa: Allocator) Themes {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Themes) void {
        var it = self.map.iterator();
        while (it.next()) |entry| {
            clear(self.gpa, entry.value_ptr);
            entry.value_ptr.deinit(self.gpa);
            self.gpa.free(entry.key_ptr.*);
        }
        self.map.deinit(self.gpa);
        self.names.deinit(self.gpa);
    }

    fn clear(gpa: Allocator, colors: *Colors) void {
        var keys = colors.keyIterator();
        while (keys.next()) |key| gpa.free(key.*);
        colors.clearRetainingCapacity();
    }

    /// The theme `name` has the colors of the themerc `text`. A theme set
    /// again gets the new colors.
    pub fn set(self: *Themes, name: []const u8, text: []const u8) !void {
        const slot = try self.map.getOrPut(self.gpa, name);
        if (!slot.found_existing) {
            slot.key_ptr.* = try self.gpa.dupe(u8, name);
            errdefer self.gpa.free(slot.key_ptr.*);
            slot.value_ptr.* = .empty;
            try self.names.append(self.gpa, slot.key_ptr.*);
        } else {
            clear(self.gpa, slot.value_ptr);
        }
        var it = themerc.iterate(text);
        while (it.next()) |entry| {
            const owned = try self.gpa.dupe(u8, entry.key);
            const color = try slot.value_ptr.getOrPut(self.gpa, owned);
            if (color.found_existing) self.gpa.free(owned);
            color.value_ptr.* = entry.color;
        }
    }

    /// The colors of the theme `name`; a theme that the page did not give
    /// has none.
    pub fn get(self: *const Themes, name: []const u8) *const Colors {
        return self.map.getPtr(name) orelse &none;
    }

    pub fn has(self: *const Themes, name: []const u8) bool {
        return self.map.contains(name);
    }

    /// The first of `candidates` that is a theme, else the first theme, else
    /// "".
    pub fn pick(self: *const Themes, candidates: []const []const u8) []const u8 {
        for (candidates) |c| if (self.has(c)) return c;
        return if (self.names.items.len > 0) self.names.items[0] else "";
    }

    /// The two themes of win98/ (win-classic-theme), for a page without
    /// assets.js. Only when no theme is set.
    pub fn add_builtin(self: *Themes) !void {
        if (self.names.items.len > 0) return;
        try self.set("win-classic-light", builtin_light);
        try self.set("win-classic-dark", builtin_dark);
    }

    /// The colors of the theme `name` as a JSON object of "#rrggbb" values,
    /// with the keys in order, for the theme editor of the page.
    pub fn entries_json(self: *const Themes, gpa: Allocator, name: []const u8) ![]u8 {
        const colors = self.get(name);
        var keys: std.ArrayListUnmanaged([]const u8) = .empty;
        defer keys.deinit(gpa);
        var it = colors.keyIterator();
        while (it.next()) |key| try keys.append(gpa, key.*);
        mem.sort([]const u8, keys.items, {}, less);

        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        var s: std.json.Stringify = .{ .writer = &out.writer, .options = .{} };
        s.beginObject() catch return error.OutOfMemory;
        for (keys.items) |key| {
            var buf: [8]u8 = undefined;
            s.objectField(key) catch return error.OutOfMemory;
            s.write(std.fmt.bufPrint(&buf, "#{x:0>6}", .{colors.get(key).? >> 8}) catch unreachable) catch return error.OutOfMemory;
        }
        s.endObject() catch return error.OutOfMemory;
        return out.toOwnedSlice();
    }

    fn less(_: void, a: []const u8, b: []const u8) bool {
        return mem.order(u8, a, b) == .lt;
    }
};


const builtin_light =
    \\active_color_1=#0a246a
    \\inactive_color_1=#808080
    \\active_color_2=#d4d0c8
    \\active_hilight_2=#ffffff
    \\active_shadow_2=#808080
    \\active_border_color=#404040
    \\active_text_color=#ffffff
    \\inactive_text_color=#d4d0c8
    \\active_gradient_color=#a6caf0
    \\inactive_gradient_color=#808080
    \\buttons_color=#000000
    \\desktop_color=#3a6ea5
    \\tooltip_color=#ffe0a8
    \\tooltip_text_color=#000000
    \\bar_color=#ffffff
    \\bar_text_color=#000000
    \\bar_selected_text_color=#000000
    \\bar_empty_text_color=#808080
;

const builtin_dark =
    \\active_color_1=#6c2525
    \\inactive_color_1=#434444
    \\active_color_2=#303131
    \\active_hilight_2=#575858
    \\active_shadow_2=#212222
    \\active_border_color=#060606
    \\active_text_color=#dddddd
    \\inactive_text_color=#8d8d8d
    \\active_gradient_color=#6c2525
    \\inactive_gradient_color=#434444
    \\buttons_color=#dddddd
    \\desktop_color=#29272b
    \\tooltip_color=#ffe0a8
    \\tooltip_text_color=#000000
    \\bar_color=#000000
    \\bar_text_color=#a1a1a1
    \\bar_selected_text_color=#ffffff
    \\bar_empty_text_color=#1d2023
;


test "set, get, pick and the builtin themes" {
    var themes: Themes = .init(testing.allocator);
    defer themes.deinit();
    try testing.expectEqualStrings("", themes.pick(&.{"x"}));
    try themes.add_builtin();
    try testing.expectEqual(@as(usize, 2), themes.names.items.len);
    try testing.expectEqual(@as(?u32, 0x0a246aff), themes.get("win-classic-light").get("active_color_1"));
    try testing.expectEqual(@as(?u32, 0x6c2525ff), themes.get("win-classic-dark").get("active_color_1"));
    try testing.expectEqual(@as(?u32, null), themes.get("other").get("active_color_1"));
    try testing.expectEqualStrings("win-classic-dark", themes.pick(&.{ "nope", "win-classic-dark" }));
    try testing.expectEqualStrings("win-classic-light", themes.pick(&.{"nope"}));
    // A second add_builtin does nothing; a theme set again has the new
    // colors, and the last line of a key wins.
    try themes.add_builtin();
    try themes.set("win-classic-light", "active_color_1=#111111\nactive_color_1=#222222\n");
    try testing.expectEqual(@as(usize, 2), themes.names.items.len);
    try testing.expectEqual(@as(?u32, 0x222222ff), themes.get("win-classic-light").get("active_color_1"));
    try testing.expectEqual(@as(?u32, null), themes.get("win-classic-light").get("active_color_2"));
}

test "entries_json: the keys in order" {
    var themes: Themes = .init(testing.allocator);
    defer themes.deinit();
    try themes.set("t", "b=#ff0000\na=#00ff00\nbutton_layout=O|C\n");
    const json = try themes.entries_json(testing.allocator, "t");
    defer testing.allocator.free(json);
    try testing.expectEqualStrings("{\"a\":\"#00ff00\",\"b\":\"#ff0000\"}", json);
}
