//! The widgets of the bar, without Wayland objects and without the files of
//! the system: the gauge, the classes of a script widget, the file systems
//! of the disk widget, the readings of the temperature widget and when it
//! reads the NVIDIA GPUs.
//! wm/widgets.zig reads the system and draws.

pub const gauge = @import("widgets/gauge.zig");
pub const class = @import("widgets/class.zig");
pub const storage = @import("widgets/storage.zig");
pub const thermal = @import("widgets/thermal.zig");
pub const nvml = @import("widgets/nvml.zig");

test {
    _ = gauge;
    _ = class;
    _ = storage;
    _ = thermal;
    _ = nvml;
}
