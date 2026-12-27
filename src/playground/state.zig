//! The controls of the playground: the values of the page (the output, the
//! themes, the configuration of kwm that changes the look, the bar, the
//! time), as a JSON object, and the description of the controls for the
//! page (`controls_json`): the page builds its form from it, so a new
//! control is a change of this file only. The constants of the Zig files
//! (decoration.zig, tab_bar.zig, notify/constants.zig) are not controls: a
//! change of a constant is a change of the Zig, and `zig build playground`
//! shows it.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;

const themerc = @import("lib").theme.themerc;
const themes_zig = @import("themes.zig");


pub const BorderStyle = enum { raised, flat };
pub const Outline = enum { none, theme };
pub const SplitTabs = enum { top, bottom };
pub const SplitBorder = enum { etched, flat };


/// The values of the controls. The page gives them as JSON with these
/// keys.
pub const Config = struct {
    // The output.
    output_width: i32 = 1280,
    output_height: i32 = 720,
    /// The scale in 120ths (wp_fractional_scale).
    scale: u32 = 120,
    /// The screen pixels for each pixel of the output, on the page.
    zoom: u32 = 1,
    font: []const u8 = "Terminus",
    font_size: i32 = 9,

    // The themes.
    prefer_dark: bool = false,
    host_theme: []const u8 = "",
    host_dark_theme: []const u8 = "",
    sandbox_theme: []const u8 = "",
    sandbox_dark_theme: []const u8 = "",
    sandbox_name: []const u8 = "code",
    sandbox_color: []const u8 = "#008080",
    sandbox_warning: bool = false,
    accent: []const u8 = "#f29718",
    critical: []const u8 = "#ff3333",

    // The border (the configuration of kwm).
    border_style: BorderStyle = .raised,
    border_width: i32 = 3,
    outline: Outline = .none,
    flat_focus: []const u8 = "#f29718",
    flat_unfocus: []const u8 = "#34373a",
    label: bool = true,
    title_bar_icon: bool = true,

    // The host windows.
    group_host: bool = true,

    // The panes (a proposal).
    split_tabs: SplitTabs = .top,
    split_border: SplitBorder = .etched,

    // The bar.
    bar_show: bool = true,
    bar_min_height: i32 = 20,
    bar_tab_height: bool = true,
    tags: []const u8 = "1 2 3 4 5 6 7 8 9",
    selected_tag: i32 = 1,
    occupied: []const u8 = "1 2 4",
    /// The tags with a window with activity (AC9).
    activity_tags: []const u8 = "",
    bar_title: bool = true,
    output_focused: bool = true,
    widgets: []const u8 = "*♪ Song  CPU 12%  !BAT 9%  Fri 19 Dec 23:45",

    // The time.
    animate: bool = false,
    blink_on: bool = true,

    /// A color of the controls, 0xRRGGBBAA; `fallback` for a bad value.
    pub fn color(value: []const u8, fallback: u32) u32 {
        return themerc.parse_hex(value) orelse fallback;
    }

    pub fn host_theme_name(self: *const Config) []const u8 {
        return if (self.prefer_dark) self.host_dark_theme else self.host_theme;
    }

    pub fn sandbox_theme_name(self: *const Config) []const u8 {
        return if (self.prefer_dark) self.sandbox_dark_theme else self.sandbox_theme;
    }

    /// The themes of the defaults, from the themes that the page gave.
    pub fn with_themes(self: Config, themes: *const themes_zig.Themes) Config {
        var c = self;
        if (c.host_theme.len == 0) c.host_theme = themes.pick(&.{ "win-classic-light", "win-classic" });
        if (c.host_dark_theme.len == 0) c.host_dark_theme = themes.pick(&.{"win-classic-dark"});
        if (c.sandbox_theme.len == 0) c.sandbox_theme = themes.pick(&.{ "win-classic-sandbox-code", "win-classic-light" });
        if (c.sandbox_dark_theme.len == 0) c.sandbox_dark_theme = themes.pick(&.{ "win-classic-sandbox-code-dark", "win-classic-dark" });
        return c;
    }

    /// The Config of the JSON `text`; a key that is not a control is
    /// ignored, a missing key has its default.
    pub fn parse(gpa: Allocator, text: []const u8) !std.json.Parsed(Config) {
        // The texts are copies: the page frees `text` after the call.
        return std.json.parseFromSlice(Config, gpa, text, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
    }
};


/// A value of a control: a number, a text or a flag.
pub const Value = union(enum) {
    int: i64,
    str: []const u8,
    flag: bool,

    pub fn jsonStringify(self: Value, jws: anytype) !void {
        switch (self) {
            .int => |v| try jws.write(v),
            .str => |v| try jws.write(v),
            .flag => |v| try jws.write(v),
        }
    }
};

pub const Option = struct {
    value: Value,
    text: []const u8,

    pub fn jsonStringify(self: Option, jws: anytype) !void {
        try jws.beginArray();
        try jws.write(self.value);
        try jws.write(self.text);
        try jws.endArray();
    }
};

pub const Field = struct {
    pub const Type = enum { number, text, bool, select, color, theme };

    key: []const u8,
    label: []const u8,
    type: Type,
    def: Value,
    min: ?i32 = null,
    options: []const Option = &.{},
};

pub const Group = struct {
    title: []const u8,
    fields: []const Field,
};


fn opt(value: anytype, text: []const u8) Option {
    const v: Value = switch (@TypeOf(value)) {
        comptime_int, i32, i64, u32 => .{ .int = value },
        bool => .{ .flag = value },
        else => .{ .str = value },
    };
    return .{ .value = v, .text = text };
}

const defaults: Config = .{};

/// The controls, in the order of the page.
pub const groups: []const Group = &.{
    .{ .title = "Output", .fields = &.{
        .{ .key = "output_width", .label = "width (logical px)", .type = .number, .def = .{ .int = defaults.output_width }, .min = 200 },
        .{ .key = "output_height", .label = "height (logical px)", .type = .number, .def = .{ .int = defaults.output_height }, .min = 200 },
        .{ .key = "scale", .label = "scale", .type = .select, .def = .{ .int = defaults.scale }, .options = &.{
            opt(120, "1"), opt(150, "1.25"), opt(180, "1.5"), opt(240, "2"), opt(360, "3"),
        } },
        .{ .key = "zoom", .label = "zoom (screen px per px)", .type = .select, .def = .{ .int = defaults.zoom }, .options = &.{
            opt(1, "1×"), opt(2, "2×"), opt(3, "3×"), opt(4, "4×"), opt(6, "6×"), opt(8, "8×"), opt(12, "12×"),
        } },
        .{ .key = "font", .label = "bar font (Terminus: bitmap)", .type = .text, .def = .{ .str = defaults.font } },
        .{ .key = "font_size", .label = "font size (points)", .type = .number, .def = .{ .int = defaults.font_size }, .min = 4 },
    } },
    .{ .title = "Themes (xfwm4/themerc)", .fields = &.{
        .{ .key = "prefer_dark", .label = "dark color scheme", .type = .bool, .def = .{ .flag = false } },
        .{ .key = "host_theme", .label = "host theme", .type = .theme, .def = .{ .str = "" } },
        .{ .key = "host_dark_theme", .label = "host dark theme", .type = .theme, .def = .{ .str = "" } },
        .{ .key = "sandbox_theme", .label = "sandbox theme", .type = .theme, .def = .{ .str = "" } },
        .{ .key = "sandbox_dark_theme", .label = "sandbox dark theme", .type = .theme, .def = .{ .str = "" } },
        .{ .key = "sandbox_name", .label = "sandbox name", .type = .text, .def = .{ .str = defaults.sandbox_name } },
        .{ .key = "sandbox_color", .label = "sandbox color", .type = .color, .def = .{ .str = defaults.sandbox_color } },
        .{ .key = "sandbox_warning", .label = "sandbox warning (!!!)", .type = .bool, .def = .{ .flag = false } },
        .{ .key = "accent", .label = "widget_colors.accent", .type = .color, .def = .{ .str = defaults.accent } },
        .{ .key = "critical", .label = "widget_colors.critical", .type = .color, .def = .{ .str = defaults.critical } },
    } },
    .{ .title = "Border (configuration)", .fields = &.{
        .{ .key = "border_style", .label = "style", .type = .select, .def = .{ .str = "raised" }, .options = &.{ opt("raised", "raised"), opt("flat", "flat") } },
        .{ .key = "border_width", .label = "width", .type = .number, .def = .{ .int = defaults.border_width }, .min = 0 },
        .{ .key = "outline", .label = "raised.outline", .type = .select, .def = .{ .str = "none" }, .options = &.{ opt("none", "none (mzde)"), opt("theme", "active_color_1") } },
        .{ .key = "flat_focus", .label = "color.focus (flat)", .type = .color, .def = .{ .str = defaults.flat_focus } },
        .{ .key = "flat_unfocus", .label = "color.unfocus (flat)", .type = .color, .def = .{ .str = defaults.flat_unfocus } },
        .{ .key = "label", .label = "sandbox.label", .type = .bool, .def = .{ .flag = true } },
        .{ .key = "title_bar_icon", .label = "title_bar_icon (title bars and tabs)", .type = .bool, .def = .{ .flag = true } },
    } },
    .{ .title = "Host windows", .fields = &.{
        .{ .key = "group_host", .label = "windows of the host: tabs too", .type = .bool, .def = .{ .flag = true } },
    } },
    .{ .title = "Panes (a proposal of the playground)", .fields = &.{
        .{ .key = "split_tabs", .label = "a lower pane of a split: its tabs", .type = .select, .def = .{ .str = "top" }, .options = &.{ opt("top", "a row at its top"), opt("bottom", "inverted tabs at its bottom") } },
        .{ .key = "split_border", .label = "band between the panes", .type = .select, .def = .{ .str = "etched" }, .options = &.{ opt("etched", "an etched line (shadow, highlight) in the face"), opt("flat", "flat, the face") } },
    } },
    .{ .title = "Bar", .fields = &.{
        .{ .key = "bar_show", .label = "show the bar", .type = .bool, .def = .{ .flag = true } },
        .{ .key = "bar_min_height", .label = "min_height", .type = .number, .def = .{ .int = defaults.bar_min_height }, .min = 0 },
        .{ .key = "bar_tab_height", .label = "as tall as the title bar of a host window (tabs.enabled)", .type = .bool, .def = .{ .flag = true } },
        .{ .key = "tags", .label = "tags", .type = .text, .def = .{ .str = defaults.tags } },
        .{ .key = "selected_tag", .label = "selected tag (1 is the first)", .type = .number, .def = .{ .int = defaults.selected_tag }, .min = 1 },
        .{ .key = "occupied", .label = "tags with windows", .type = .text, .def = .{ .str = defaults.occupied } },
        .{ .key = "activity_tags", .label = "tags with activity (AC9)", .type = .text, .def = .{ .str = defaults.activity_tags } },
        .{ .key = "bar_title", .label = "the bar shows the title", .type = .bool, .def = .{ .flag = true } },
        .{ .key = "output_focused", .label = "the output has the focus", .type = .bool, .def = .{ .flag = true } },
        .{ .key = "widgets", .label = "widgets (!critical, *accent)", .type = .text, .def = .{ .str = defaults.widgets } },
    } },
    .{ .title = "Time", .fields = &.{
        .{ .key = "animate", .label = "run the clock (timeout bars, flashing)", .type = .bool, .def = .{ .flag = false } },
        .{ .key = "blink_on", .label = "flash phase on (when stopped)", .type = .bool, .def = .{ .flag = true } },
    } },
};


/// The names of the presets of the scene, with their texts for the page.
pub const presets = [_]struct { name: []const u8, text: []const u8 }{
    .{ .name = "default", .text = "windows and host windows" },
    .{ .name = "fullscreen", .text = "fullscreen workspace: one host window" },
    .{ .name = "splits", .text = "panes: a split tree in a host window" },
    .{ .name = "splits-fullscreen", .text = "panes in a host window that fills the output" },
    .{ .name = "host", .text = "the host windows of the windows of the host" },
    .{ .name = "activity", .text = "a busy window and tabs with activity (AC8, AC9)" },
    .{ .name = "hints", .text = "the keyboard hints: tap Ctrl and Super, or Ctrl+Space (KH)" },
};


/// The description of the controls, as JSON for the page: the groups, their
/// fields (key, label, type, def, min, options), the themes for the fields
/// of the type "theme", and the presets.
pub fn controls_json(gpa: Allocator, themes: *const themes_zig.Themes) ![]u8 {
    const defs = defaults.with_themes(themes);
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    var s: std.json.Stringify = .{ .writer = &out.writer, .options = .{} };
    write_controls(&s, themes, defs) catch return error.OutOfMemory;
    return out.toOwnedSlice();
}

fn write_controls(s: *std.json.Stringify, themes: *const themes_zig.Themes, defs: Config) !void {
    try s.beginObject();
    try s.objectField("groups");
    try s.beginArray();
    for (groups) |g| {
        try s.beginObject();
        try s.objectField("title");
        try s.write(g.title);
        try s.objectField("fields");
        try s.beginArray();
        for (g.fields) |f| {
            try s.beginObject();
            try s.objectField("key");
            try s.write(f.key);
            try s.objectField("label");
            try s.write(f.label);
            try s.objectField("type");
            try s.write(@tagName(f.type));
            try s.objectField("def");
            if (f.type == .theme) {
                try s.write(theme_default(defs, f.key));
            } else {
                try s.write(f.def);
            }
            if (f.min) |m| {
                try s.objectField("min");
                try s.write(m);
            }
            if (f.type == .theme) {
                try s.objectField("options");
                try s.beginArray();
                for (themes.names.items) |name| try s.write(Option{ .value = .{ .str = name }, .text = name });
                try s.endArray();
            } else if (f.options.len > 0) {
                try s.objectField("options");
                try s.write(f.options);
            }
            try s.endObject();
        }
        try s.endArray();
        try s.endObject();
    }
    try s.endArray();
    try s.objectField("presets");
    try s.write(presets);
    try s.endObject();
}

fn theme_default(defs: Config, key: []const u8) []const u8 {
    if (mem.eql(u8, key, "host_theme")) return defs.host_theme;
    if (mem.eql(u8, key, "host_dark_theme")) return defs.host_dark_theme;
    if (mem.eql(u8, key, "sandbox_theme")) return defs.sandbox_theme;
    return defs.sandbox_dark_theme;
}


test "parse: the keys of the page, the defaults for the missing ones, unknown keys ignored" {
    const parsed = try Config.parse(testing.allocator,
        \\{"output_width": 800, "scale": 240, "border_style": "flat", "font": "Iosevka", "unknown": 1, "zoom": 2}
    );
    defer parsed.deinit();
    const c = parsed.value;
    try testing.expectEqual(@as(i32, 800), c.output_width);
    try testing.expectEqual(@as(i32, 720), c.output_height);
    try testing.expectEqual(@as(u32, 240), c.scale);
    try testing.expectEqual(BorderStyle.flat, c.border_style);
    try testing.expectEqualStrings("Iosevka", c.font);
    try testing.expectEqual(@as(u32, 0x008080ff), Config.color(c.sandbox_color, 0));
    try testing.expectEqual(@as(u32, 1), Config.color("bad", 1));
}

test "controls_json: every field of Config is a control, the themes come from the page" {
    var themes: themes_zig.Themes = .init(testing.allocator);
    defer themes.deinit();
    try themes.add_builtin();
    const json = try controls_json(testing.allocator, &themes);
    defer testing.allocator.free(json);
    inline for (@typeInfo(Config).@"struct".field_names) |name| {
        var found = false;
        for (groups) |g| for (g.fields) |f| {
            if (mem.eql(u8, f.key, name)) found = true;
        };
        if (!found) {
            std.debug.print("no control for {s}\n", .{name});
            return error.TestUnexpectedResult;
        }
        try testing.expect(mem.indexOf(u8, json, "\"" ++ name ++ "\"") != null);
    }
    try testing.expect(mem.indexOf(u8, json, "\"def\":\"win-classic-light\"") != null);
    try testing.expect(mem.indexOf(u8, json, "[\"win-classic-dark\",\"win-classic-dark\"]") != null);
    try testing.expect(mem.indexOf(u8, json, "[120,\"1\"]") != null);
    try testing.expect(mem.indexOf(u8, json, "\"presets\":[{\"name\":\"default\"") != null);
    // The defaults of the themes.
    const defs = Config.with_themes(.{}, &themes);
    try testing.expectEqualStrings("win-classic-light", defs.host_theme);
    try testing.expectEqualStrings("win-classic-dark", defs.sandbox_dark_theme);
    var dark = defs;
    dark.prefer_dark = true;
    try testing.expectEqualStrings("win-classic-light", defs.host_theme_name());
    try testing.expectEqualStrings("win-classic-dark", dark.host_theme_name());
}
