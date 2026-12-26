//! The NVIDIA GPUs of the temperature widget (FEATURES.md WG11), without
//! Wayland objects and without files: when kwm reads NVML, and what it
//! shows and logs after a reading. widgets/nvml.zig in wm loads the library
//! and reads it in a thread of its own. `zig build test` runs the tests
//! below; proofs/nvml-session/ is the Rocq model of these rules.
//!
//! An open NVML keeps an NVIDIA GPU awake: the driver puts a GPU in runtime
//! D3 only when no program uses it. Thus one reading opens NVML, reads it
//! and closes it again (`read`), and kwm starts a reading only while a GPU
//! is awake (`tick`).

const std = @import("std");
const testing = std.testing;

/// Why a reading gives no GPUs.
pub const Cause = enum {
    /// dlopen did not find libnvidia-ml.so.1.
    no_library,
    /// nvmlInit failed: no driver, a driver of another version, no GPU.
    no_driver,
    /// NVML is open, but it does not give the number of GPUs.
    read_failed,
};

pub const Outcome = union(enum) {
    ok,
    failed: Cause,
};

/// The state of the main thread.
pub const State = struct {
    /// A reading runs in the thread.
    busy: bool = false,
    /// The widget shows the GPUs of the last reading.
    shown: bool = false,
    /// The cause that kwm logged last. A reading that succeeds clears it.
    logged: ?Cause = null,
};

/// At an update of the widget. `enabled` is the option `nvidia_smi`, `awake`
/// is true while an NVIDIA GPU is not in runtime suspend. Return true when
/// the thread must read NVML now.
pub fn tick(s: *State, enabled: bool, awake: bool) bool {
    if (!enabled or !awake) {
        s.shown = false;
        return false;
    }
    if (s.busy) return false;
    s.busy = true;
    return true;
}

/// The thread gave `outcome`. Return the cause to log, or null.
pub fn done(s: *State, outcome: Outcome) ?Cause {
    s.busy = false;
    switch (outcome) {
        .ok => {
            s.shown = true;
            s.logged = null;
            return null;
        },
        .failed => |cause| {
            s.shown = false;
            if (s.logged == cause) return null;
            s.logged = cause;
            return cause;
        },
    }
}

/// The library, for the thread: kwm loads it one time.
pub const Library = enum { untried, loaded, missing };

/// One reading, in the thread. `driver` has `load() bool` (dlopen),
/// `init() bool` (nvmlInit), `read() bool` (the GPUs) and `shutdown()`
/// (nvmlShutdown). NVML is closed again before this function returns.
pub fn read(library: *Library, driver: anytype) Outcome {
    if (library.* == .untried) library.* = if (driver.load()) .loaded else .missing;
    if (library.* == .missing) return .{ .failed = .no_library };
    if (!driver.init()) return .{ .failed = .no_driver };
    defer driver.shutdown();
    if (!driver.read()) return .{ .failed = .read_failed };
    return .ok;
}


const Fake = struct {
    library: bool = true,
    init_ok: bool = true,
    read_ok: bool = true,
    loads: u32 = 0,
    inits: u32 = 0,
    reads: u32 = 0,
    shutdowns: u32 = 0,

    fn load(self: *Fake) bool {
        self.loads += 1;
        return self.library;
    }
    fn init(self: *Fake) bool {
        self.inits += 1;
        return self.init_ok;
    }
    fn read(self: *Fake) bool {
        self.reads += 1;
        return self.read_ok;
    }
    fn shutdown(self: *Fake) void {
        self.shutdowns += 1;
    }
};

test "a reading closes NVML again" {
    var library: Library = .untried;
    var fake: Fake = .{};
    try testing.expectEqual(Outcome.ok, read(&library, &fake));
    fake.read_ok = false;
    try testing.expectEqual(Outcome{ .failed = .read_failed }, read(&library, &fake));
    try testing.expectEqual(2, fake.inits);
    try testing.expectEqual(2, fake.shutdowns);
}

test "a failed nvmlInit needs no nvmlShutdown" {
    var library: Library = .untried;
    var fake: Fake = .{ .init_ok = false };
    try testing.expectEqual(Outcome{ .failed = .no_driver }, read(&library, &fake));
    try testing.expectEqual(0, fake.reads);
    try testing.expectEqual(0, fake.shutdowns);
}

test "kwm loads the library one time" {
    var library: Library = .untried;
    var fake: Fake = .{ .library = false };
    try testing.expectEqual(Outcome{ .failed = .no_library }, read(&library, &fake));
    fake.library = true;
    try testing.expectEqual(Outcome{ .failed = .no_library }, read(&library, &fake));
    try testing.expectEqual(1, fake.loads);
    try testing.expectEqual(0, fake.inits);

    library = .untried;
    _ = read(&library, &fake);
    _ = read(&library, &fake);
    try testing.expectEqual(2, fake.loads);
}

test "no reading while the GPUs sleep or without the option" {
    var s: State = .{ .shown = true };
    try testing.expect(!tick(&s, true, false));
    try testing.expect(!s.shown);
    try testing.expect(!tick(&s, false, true));
    try testing.expect(!s.busy);
}

test "one reading at a time" {
    var s: State = .{};
    try testing.expect(tick(&s, true, true));
    try testing.expect(!tick(&s, true, true));
    _ = done(&s, .ok);
    try testing.expect(tick(&s, true, true));
}

test "the widget shows the GPUs after a reading that succeeds" {
    var s: State = .{};
    _ = tick(&s, true, true);
    _ = done(&s, .{ .failed = .no_driver });
    try testing.expect(!s.shown);
    _ = tick(&s, true, true);
    _ = done(&s, .ok);
    try testing.expect(s.shown);
}

test "kwm logs a cause one time" {
    var s: State = .{};
    try testing.expectEqual(Cause.no_driver, done(&s, .{ .failed = .no_driver }).?);
    try testing.expectEqual(null, done(&s, .{ .failed = .no_driver }));
    try testing.expectEqual(Cause.read_failed, done(&s, .{ .failed = .read_failed }).?);
    _ = done(&s, .ok);
    try testing.expectEqual(Cause.read_failed, done(&s, .{ .failed = .read_failed }).?);
}
