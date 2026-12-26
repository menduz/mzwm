//! Widgets of the bar. `bar.center` and `bar.right` are lists of widgets.
//!
//! Each widget has the click options of waybar modules: `on_click`,
//! `on_click_right`, `on_click_middle`, `on_scroll_up` and `on_scroll_down`.
//! Each one is a shell command.

const std = @import("std");
const Type = std.builtin.Type;

pub const Meter = clickable(struct {
    /// .braille: two braille cells with 17 levels, as the waybar meters.
    /// .percent: the number, for example "46%".
    format: enum { braille, percent } = .braille,
    /// Milliseconds between two updates.
    interval: u32 = 1000,
    /// Percentages for the warning and critical colors.
    warning: u8 = 70,
    critical: u8 = 90,
});

/// Vertical bars side by side, one for each value, as high as a tray icon,
/// with a border in the inactive color of the symbolic icons. The CPU bar
/// has a column for each core, without borders: one pixel each, or more
/// if the bar is wider. The tooltip has a line for each bar. Refer to src/lib/widgets/gauge.zig.
pub const Gauge = clickable(struct {
    /// The values of the bars, from left to right. At most 4.
    bars: []const enum { memory, cpu } = &.{ .memory, .cpu },
    /// Milliseconds between two updates.
    interval: u32 = 1000,
    /// Percentages for the warning and critical colors.
    warning: u8 = 70,
    critical: u8 = 90,
});

pub const Temperature = clickable(struct {
    /// .braille: the hottest sensor as a meter, as the CPU meter.
    /// .celsius: the temperature of the hottest sensor, for example "54C".
    /// The tooltip has the temperatures of all the sensors, with the
    /// warning and critical colors of the meter. kwm ignores
    /// the values of 0°C or less and above 150°C (errors of the sensor).
    format: enum { braille, celsius } = .braille,
    /// The names of hwmon devices (the file "name") to ignore, for example
    /// .{ "legion_hwmon" } for a sensor that gives wrong values.
    ignore: []const []const u8 = &.{},
    /// Also show the NVIDIA GPUs. Their driver has no hwmon device: kwm
    /// reads them from NVML, the library of the driver (the name of the
    /// option is from when kwm started nvidia-smi). kwm does not read NVML
    /// while the GPUs sleep (runtime D3), because NVML wakes them.
    nvidia_smi: bool = false,
    /// Degrees Celsius: the widget shows only when the hottest sensor is at
    /// this temperature or more. null: always.
    show: ?i32 = null,
    /// Degrees Celsius of an empty meter and of a full meter.
    low: i32 = 40,
    high: i32 = 80,
    interval: u32 = 2000,
    /// Percentages of the meter for the warning and critical colors.
    warning: u8 = 70,
    critical: u8 = 90,
});

pub const Clock = clickable(struct {
    /// strftime(3) formats of the text and of the tooltip.
    format: [:0]const u8 = "%a %d %H:%M",
    tooltip: [:0]const u8 = "%Y-%m-%dT%H:%M:%S%z",
    interval: u32 = 1000,
});

pub const Disk = clickable(struct {
    /// A path in the file system to read. null: all the mounted file systems
    /// on a block device or in a ZFS pool, but not the boot partition. Refer
    /// to src/lib/widgets/storage.zig.
    path: ?[:0]const u8 = null,
    /// Show the widget when this percentage of a disk is used, or more.
    show: u8 = 0,
    /// Show the widget in the critical color when fewer bytes are free on a
    /// disk.
    alert: u64 = 0,
    /// Read the space of the ZFS pools with `zfs list` (all the datasets and
    /// snapshots of a pool). statvfs(3) of a dataset gives only the bytes of
    /// that dataset. Without `path` only.
    zfs: bool = false,
    interval: u32 = 30_000,
});

pub const Battery = clickable(struct {
    /// The name in /sys/class/power_supply. null: the first of BAT0 to BAT9.
    name: ?[]const u8 = null,
    /// Percentages for the warning and critical colors on battery.
    warning: u8 = 30,
    critical: u8 = 15,
    interval: u32 = 5000,
});

pub const Network = clickable(struct {
    /// The interface. null: the interface of the default route.
    interface: ?[]const u8 = null,
    /// Text formats. {ifname}, {ipaddr}, {down} and {up} are replaced.
    /// {down} and {up} are bytes per second, for example "1.2M".
    format: []const u8 = "⇣{down} ⇡{up}",
    format_disconnected: []const u8 = "disconnected",
    tooltip: []const u8 = "{ifname} {ipaddr}\n⇣{down} ⇡{up}",
    interval: u32 = 1000,
});

pub const Script = clickable(struct {
    /// A shell command. Each line that it writes updates the widget.
    exec: []const u8,
    /// Milliseconds between two runs of `exec`. With 0, `exec` runs one time
    /// and continues to write lines. When it stops, the widget hides, and
    /// kwm starts it again 30 seconds later.
    interval: u32 = 0,
    /// .text: the line is the text.
    /// .json: the line is an object with "text", "tooltip" and "class", as
    /// waybar reads it. The classes "warning" and "critical" select colors,
    /// "blink" flashes, and "badge" fills the widget with the color (refer
    /// to src/lib/widgets/class.zig).
    /// A tooltip line that starts with ^#RRGGBBAA has that color.
    /// "tooltip_on_click" is a list with a shell command for each line of
    /// the tooltip. A click on the line runs the command.
    return_type: enum { text, json } = .text,
});

pub const Widget = union(enum) {
    memory: Meter,
    cpu: Meter,
    gauge: Gauge,
    temperature: Temperature,
    clock: Clock,
    disk: Disk,
    battery: Battery,
    network: Network,
    script: Script,
};

pub const click_fields = [_][]const u8 {
    "on_click",
    "on_click_right",
    "on_click_middle",
    "on_scroll_up",
    "on_scroll_down",
};


/// Add the optional click options to the fields of `T`.
fn clickable(comptime T: type) type {
    const fields = @import("meta.zig").fieldInfos(T);
    const len = fields.len + click_fields.len;

    var names: [len][]const u8 = undefined;
    var types: [len]type = undefined;
    var attrs: [len]Type.Struct.FieldAttributes = undefined;

    for (0.., fields) |i, field| {
        names[i] = field.name;
        types[i] = field.type;
        attrs[i] = Type.Struct.FieldAttributes {
            .@"comptime" = field.attrs.@"comptime",
            .@"align" = field.attrs.@"align",
            .default_value_ptr = field.attrs.default_value_ptr,
        };
    }

    const none: ?[]const u8 = null;
    for (fields.len.., click_fields) |i, name| {
        names[i] = name;
        types[i] = ?[]const u8;
        attrs[i] = Type.Struct.FieldAttributes {
            .@"comptime" = false,
            .@"align" = @alignOf(?[]const u8),
            .default_value_ptr = &none,
        };
    }

    return @Struct(.auto, null, &names, &types, &attrs);
}
