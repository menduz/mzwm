//! The keyboard focus, without Wayland objects: the focus that follows the
//! pointer, and the focus after a drag and drop. wm/seat.zig applies them.

pub const hover = @import("focus/hover.zig");
pub const refocus = @import("focus/refocus.zig");

test {
    _ = hover;
    _ = refocus;
}
