//! The widgets of the bar, without Wayland objects and without the files of
//! the system: the gauge, the classes of a script widget, the file systems
//! of the disk widget and the readings of the temperature widget.
//! wm/widgets.zig reads the system and draws.

pub const gauge = @import("widgets/gauge.zig");
pub const class = @import("widgets/class.zig");
pub const storage = @import("widgets/storage.zig");
pub const thermal = @import("widgets/thermal.zig");

test {
    _ = gauge;
    _ = class;
    _ = storage;
    _ = thermal;
}
