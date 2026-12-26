//! The tray of the bar, without Wayland objects: the size of the icons, the
//! collapsed tray and the rows of the menu of an item. wm/tray.zig speaks
//! StatusNotifierItem on D-Bus and draws with them.

pub const icon = @import("tray/icon.zig");
pub const collapse = @import("tray/collapse.zig");
pub const menu_rows = @import("tray/menu_rows.zig");

test {
    _ = icon;
    _ = collapse;
    _ = menu_rows;
}
