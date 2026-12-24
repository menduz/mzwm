//! The colors of kwm, without Wayland objects: the palette of the GTK theme
//! (xfwm4/themerc of win-classic-theme), the color of the desktop, and the
//! settings of the desktop portal that kwm follows. wm/theme.zig reads the
//! theme and gives the colors to the Wayland files.

pub const palette = @import("theme/palette.zig");
pub const themerc = @import("theme/themerc.zig");
pub const desktop = @import("theme/desktop.zig");
pub const portal_setting = @import("theme/portal_setting.zig");

test {
    _ = palette;
    _ = themerc;
    _ = desktop;
    _ = portal_setting;
}
