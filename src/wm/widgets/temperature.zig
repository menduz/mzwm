//! Temperature widget: the hottest sensor of /sys/class/hwmon as a meter.
//! The tooltip has all the sensors, one on each line. Without sensors, the
//! widget hides.
//!
//! With `nvidia_smi`, the widget also shows the NVIDIA GPUs. Their driver
//! has no hwmon device: nvml.zig reads them in a thread, and the widget uses
//! its last reading.

const std = @import("std");
const fmt = std.fmt;
const mem = std.mem;
const Io = std.Io;

const common = @import("common.zig");
const nvml = @import("nvml.zig");
const thermal = @import("lib").widgets.thermal;
const ctx = common.ctx;

/// kwm ignores the sensors after this number.
const max_readings = 64;

pub fn update(cfg: anytype, out: *common.Output) !void {
    var readings: [max_readings + nvml.max_gpus]thermal.Reading = undefined;
    var count = read_sensors(cfg.ignore, readings[0..max_readings]);
    if (cfg.nvidia_smi) count += nvml.gpus(readings[count..]);
    const all = readings[0..count];
    mem.sort(thermal.Reading, all, {}, thermal.less_than);

    const hottest = thermal.hottest(all) orelse {
        out.hidden = true;
        return;
    };
    out.hidden = !thermal.shown(hottest.millidegrees, cfg.show);

    const percent = thermal.percent(hottest.millidegrees, cfg.low, cfg.high);
    const color = common.level_color(percent, cfg.warning, cfg.critical);
    switch (cfg.format) {
        .braille => try common.append_braille(&out.text, color, percent),
        .celsius => {
            var buffer: [16]u8 = undefined;
            const text = try thermal.celsius_text(&buffer, hottest.millidegrees);
            try common.append_colored(&out.text, color, text);
        },
    }

    // A sensor above the warning or critical percentage has that color.
    // Refer to tooltip_line.zig.
    for (all, 0..) |*r, i| {
        if (i > 0) try out.tooltip.append(ctx.gpa, '\n');
        const level = thermal.percent(r.millidegrees, cfg.low, cfg.high);
        if (common.level_color(level, cfg.warning, cfg.critical)) |c| {
            try out.tooltip.print(ctx.gpa, "^#{x:0>8}", .{ c });
        }
        try out.tooltip.print(ctx.gpa, "{f}", .{ r.* });
    }
}


/// Read the temp<N>_input files of the hwmon devices into `readings`. The
/// devices with a name in `ignore` are not read. Return the number of
/// readings. A sensor that gives an error (for example a device that
/// sleeps) or a wrong value is not in the list.
fn read_sensors(ignore: []const []const u8, readings: []thermal.Reading) usize {
    var class = Io.Dir.openDirAbsolute(ctx.io, "/sys/class/hwmon", .{ .iterate = true }) catch return 0;
    defer class.close(ctx.io);

    var count: usize = 0;
    var devices = class.iterate();
    while (devices.next(ctx.io) catch null) |device| {
        const hwmon = thermal.parse_index(device.name, "hwmon", "") orelse continue;
        var dir = class.openDir(ctx.io, device.name, .{ .iterate = true }) catch continue;
        defer dir.close(ctx.io);

        var name_buffer: [64]u8 = undefined;
        const name = read_text(dir, "name", &name_buffer) orelse device.name;
        if (thermal.ignored(name, ignore)) continue;

        var files = dir.iterate();
        while (files.next(ctx.io) catch null) |file| {
            if (count == readings.len) return count;
            const index = thermal.parse_index(file.name, "temp", "_input") orelse continue;

            var value_buffer: [32]u8 = undefined;
            const value = read_text(dir, file.name, &value_buffer) orelse continue;
            const millidegrees = fmt.parseInt(i64, value, 10) catch continue;
            if (!thermal.plausible(millidegrees)) continue;

            var path_buffer: [32]u8 = undefined;
            const label_path = fmt.bufPrint(&path_buffer, "temp{}_label", .{ index }) catch continue;
            var label_buffer: [64]u8 = undefined;
            const label = read_text(dir, label_path, &label_buffer);

            readings[count] = .init(hwmon, index, millidegrees, name, label);
            count += 1;
        }
    }
    return count;
}


/// The text of a file in `dir`, without the new line. null: an error.
fn read_text(dir: Io.Dir, path: []const u8, buffer: []u8) ?[]const u8 {
    const text = dir.readFile(ctx.io, path, buffer) catch return null;
    return mem.trim(u8, text, " \n");
}
