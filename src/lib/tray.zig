//! The tray of the bar, without Wayland objects: the size of the icons and
//! the collapsed tray. wm/tray.zig speaks StatusNotifierItem on D-Bus and
//! draws with them.

pub const icon = @import("tray/icon.zig");
pub const collapse = @import("tray/collapse.zig");

test {
    _ = icon;
    _ = collapse;
}
