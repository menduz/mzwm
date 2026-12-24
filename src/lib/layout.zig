//! The rules of the layouts, without Wayland objects: the accordion of the
//! deck layout, the cycle of the layouts and the number of master windows.
//! The layouts themselves place Wayland windows: wm/layout.zig.

pub const accordion = @import("layout/accordion.zig");
pub const cycle = @import("layout/cycle.zig");
pub const nmaster = @import("layout/nmaster.zig");

test {
    _ = accordion;
    _ = cycle;
    _ = nmaster;
}
