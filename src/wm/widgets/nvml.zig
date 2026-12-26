//! The NVIDIA GPUs of the temperature widget (FEATURES.md WG11). Their
//! driver has no hwmon device; NVML, the library of the driver, gives their
//! temperatures. lib/widgets/nvml.zig has the rules: when kwm reads NVML,
//! and what it shows and logs after a reading.
//!
//! A reading (nvmlInit, the reads, nvmlShutdown) takes about 20 ms, thus it
//! runs in a thread of its own. The main thread writes one byte to a pipe
//! for each reading; the thread writes the result to a second pipe, which
//! the main loop polls with the pipes of the script widgets. kwm starts the
//! thread at the first reading, and loads the library with dlopen in the
//! thread: kwm does not link to the library, thus it starts also without
//! the NVIDIA driver.

const std = @import("std");
const mem = std.mem;
const linux = std.os.linux;
const log = std.log.scoped(.widgets);
const Io = std.Io;

const posix = @import("posix");

const common = @import("common.zig");
const lib = @import("lib").widgets;
const rules = lib.nvml;
const thermal = lib.thermal;
const ctx = common.ctx;

pub const max_gpus = 4;

/// The names of the library: the name that the dynamic linker finds, then
/// the place of the driver on NixOS (the dynamic linker of NixOS does not
/// look there).
const library_names = [_][*:0]const u8{
    "libnvidia-ml.so.1",
    "/run/opengl-driver/lib/libnvidia-ml.so.1",
};

const Gpu = extern struct {
    millidegrees: i64,
    name: [64]u8,
    name_len: u8,
};

/// The result of one reading, from the thread to the main thread. It is
/// smaller than PIPE_BUF, thus one write sends it all.
const Message = extern struct {
    /// 0: the reading succeeded. Else the Cause + 1.
    outcome: u8,
    count: u8,
    gpus: [max_gpus]Gpu,
    /// Why the reading failed: the text of dlerror or of nvmlErrorString.
    text: [128]u8,
    text_len: u8,

    fn set_text(self: *Message, text: []const u8) void {
        const len = @min(text.len, self.text.len);
        @memcpy(self.text[0..len], text[0..len]);
        self.text_len = @intCast(len);
    }
};

comptime {
    std.debug.assert(@sizeOf(Message) <= 4096);
}

// The main thread ---------------------------------------------------------

var state: rules.State = .{};
/// [0]: the thread reads the requests. [1]: the main thread writes them.
var requests: [2]posix.fd_t = .{ -1, -1 };
/// [0]: the main thread reads the results. [1]: the thread writes them.
var results: [2]posix.fd_t = .{ -1, -1 };
var started = false;
/// The thread did not start. kwm does not try again.
var start_failed = false;
/// The last reading that succeeded.
var last: Message = undefined;


/// At an update of a temperature widget. `enabled` is the option
/// `nvidia_smi`. Ask the thread for a reading when an NVIDIA GPU is awake
/// and no reading runs.
pub fn tick(enabled: bool) void {
    const awake = enabled and nvidia_awake();
    if (awake and !start()) {
        _ = rules.tick(&state, false, false);
        return;
    }
    if (!rules.tick(&state, enabled, awake)) return;
    const byte: [1]u8 = .{ 1 };
    if (linux.errno(linux.write(requests[1], &byte, 1)) != .SUCCESS) {
        log.err("nvml: write to the thread failed", .{});
        _ = rules.done(&state, .{ .failed = .read_failed });
    }
}


/// The file descriptor of the results while a reading runs, for poll.
pub fn fd() ?posix.fd_t {
    return if (state.busy) results[0] else null;
}


/// Read the result of the thread. Return true when it came.
pub fn handle() bool {
    var message: Message = undefined;
    const bytes = mem.asBytes(&message);
    const n = posix.read(results[0], bytes) catch |err| switch (err) {
        error.WouldBlock => return false,
        else => 0,
    };
    const outcome: rules.Outcome = if (n != bytes.len)
        .{ .failed = .read_failed }
    else if (message.outcome == 0)
        .ok
    else
        .{ .failed = @enumFromInt(message.outcome - 1) };
    if (outcome == .ok) last = message;
    if (rules.done(&state, outcome)) |cause| {
        const text = if (n == bytes.len) message.text[0..message.text_len] else "no result from the thread";
        log.warn("nvml: no NVIDIA GPU temperatures: {s}: {s}", .{ @tagName(cause), text });
    }
    return true;
}


/// Put the GPUs of the last reading in `readings`. Return their number.
pub fn gpus(readings: []thermal.Reading) usize {
    if (!state.shown) return 0;
    var count: usize = 0;
    for (last.gpus[0..last.count], 0..) |*gpu, i| {
        if (count == readings.len) break;
        if (!thermal.plausible(gpu.millidegrees)) continue;
        readings[count] = .init(thermal.nvidia_device, @intCast(i), gpu.millidegrees, "nvidia", gpu.name[0..gpu.name_len]);
        count += 1;
    }
    return count;
}


/// Make the pipes and start the thread, one time. Return false when that
/// failed.
fn start() bool {
    if (started) return true;
    if (start_failed) return false;
    start_failed = true;
    if (linux.errno(linux.pipe2(&requests, .{ .CLOEXEC = true })) != .SUCCESS) {
        log.err("nvml: pipe2 failed", .{});
        return false;
    }
    if (linux.errno(linux.pipe2(&results, .{ .CLOEXEC = true, .NONBLOCK = true })) != .SUCCESS) {
        log.err("nvml: pipe2 failed", .{});
        posix.close(requests[0]);
        posix.close(requests[1]);
        return false;
    }
    // The thread gets the signal mask of the main thread, which blocks the
    // signals of the signalfd of kwm.
    const thread = std.Thread.spawn(.{ .stack_size = 1024 * 1024 }, run, .{}) catch |err| {
        log.err("nvml: the thread did not start: {}", .{ err });
        for ([_]posix.fd_t{ requests[0], requests[1], results[0], results[1] }) |f| posix.close(f);
        return false;
    };
    thread.detach();
    start_failed = false;
    started = true;
    return true;
}


/// True when an NVIDIA display controller of /sys/bus/pci is not in runtime
/// suspend. False without an NVIDIA GPU. The headless test (nix/test-nvml.sh)
/// gives a directory of devices in KWM_TEST_PCI_DEVICES.
fn nvidia_awake() bool {
    const devices_path = ctx.env.get("KWM_TEST_PCI_DEVICES") orelse "/sys/bus/pci/devices";
    var bus = Io.Dir.openDirAbsolute(ctx.io, devices_path, .{ .iterate = true }) catch return false;
    defer bus.close(ctx.io);

    var devices = bus.iterate();
    while (devices.next(ctx.io) catch null) |device| {
        var dir = bus.openDir(ctx.io, device.name, .{}) catch continue;
        defer dir.close(ctx.io);

        var buffer: [32]u8 = undefined;
        const vendor = read_text(dir, "vendor", &buffer) orelse continue;
        if (!mem.eql(u8, vendor, "0x10de")) continue;
        // Class 0x03: a display controller (not the audio device of the GPU).
        const class = read_text(dir, "class", &buffer) orelse continue;
        if (!mem.startsWith(u8, class, "0x03")) continue;
        const status = read_text(dir, "power/runtime_status", &buffer) orelse return true;
        if (!mem.eql(u8, status, "suspended")) return true;
    }
    return false;
}


/// The text of a file in `dir`, without the new line. null: an error.
fn read_text(dir: Io.Dir, path: []const u8, buffer: []u8) ?[]const u8 {
    const text = dir.readFile(ctx.io, path, buffer) catch return null;
    return mem.trim(u8, text, " \n");
}

// The thread --------------------------------------------------------------

/// nvmlReturn_t: 0 is NVML_SUCCESS.
const Return = c_int;
const Device = ?*anyopaque;
/// NVML_TEMPERATURE_GPU of nvmlTemperatureSensors_t.
const temperature_gpu: c_int = 0;

/// The functions of NVML. Only the thread uses them.
const Api = struct {
    init: *const fn () callconv(.c) Return,
    shutdown: *const fn () callconv(.c) Return,
    count: *const fn (*c_uint) callconv(.c) Return,
    handle: *const fn (c_uint, *Device) callconv(.c) Return,
    temperature: *const fn (Device, c_int, *c_uint) callconv(.c) Return,
    name: *const fn (Device, [*]u8, c_uint) callconv(.c) Return,
    error_string: *const fn (Return) callconv(.c) ?[*:0]const u8,
};

var api: Api = undefined;
var library: rules.Library = .untried;


fn run() void {
    while (true) {
        var byte: [1]u8 = undefined;
        const n = posix.read(requests[0], &byte) catch 0;
        if (n == 0) return;

        var message = mem.zeroes(Message);
        var driver: Driver = .{ .message = &message };
        message.outcome = switch (rules.read(&library, &driver)) {
            .ok => 0,
            .failed => |cause| @as(u8, @intFromEnum(cause)) + 1,
        };
        const bytes = mem.asBytes(&message);
        if (linux.errno(linux.write(results[1], bytes.ptr, bytes.len)) != .SUCCESS) return;
    }
}


/// The driver of rules.read: the calls of dlopen and of NVML, and the
/// result in `message`.
const Driver = struct {
    message: *Message,

    pub fn load(self: *Driver) bool {
        const so = for (library_names) |name| {
            if (std.c.dlopen(name, .{ .NOW = true })) |h| break h;
        } else {
            self.set_dlerror();
            return false;
        };
        inline for (.{
            .{ "init", "nvmlInit_v2" },
            .{ "shutdown", "nvmlShutdown" },
            .{ "count", "nvmlDeviceGetCount_v2" },
            .{ "handle", "nvmlDeviceGetHandleByIndex_v2" },
            .{ "temperature", "nvmlDeviceGetTemperature" },
            .{ "name", "nvmlDeviceGetName" },
            .{ "error_string", "nvmlErrorString" },
        }) |pair| {
            const pointer = std.c.dlsym(so, pair[1]) orelse {
                self.set_dlerror();
                return false;
            };
            @field(api, pair[0]) = @ptrCast(pointer);
        }
        return true;
    }

    pub fn init(self: *Driver) bool {
        return self.ok(api.init());
    }

    pub fn read(self: *Driver) bool {
        var count: c_uint = 0;
        if (!self.ok(api.count(&count))) return false;
        const m = self.message;
        for (0..@min(count, max_gpus)) |i| {
            var device: Device = null;
            if (api.handle(@intCast(i), &device) != 0) continue;
            var celsius: c_uint = 0;
            // A GPU without a temperature is not in the list.
            if (api.temperature(device, temperature_gpu, &celsius) != 0) continue;
            const gpu = &m.gpus[m.count];
            gpu.millidegrees = @as(i64, celsius) * 1000;
            if (api.name(device, &gpu.name, gpu.name.len) == 0) {
                gpu.name_len = @intCast(mem.indexOfScalar(u8, &gpu.name, 0) orelse gpu.name.len);
            }
            m.count += 1;
        }
        return true;
    }

    pub fn shutdown(_: *Driver) void {
        _ = api.shutdown();
    }

    /// True for NVML_SUCCESS. Else keep the text of the error.
    fn ok(self: *Driver, r: Return) bool {
        if (r == 0) return true;
        const text = if (api.error_string(r)) |s| mem.span(s) else "unknown error";
        self.message.set_text(text);
        return false;
    }

    fn set_dlerror(self: *Driver) void {
        const text = if (std.c.dlerror()) |s| mem.span(s) else "dlopen failed";
        self.message.set_text(text);
    }
};
