//! The states of a window and the pointer on it, without Wayland objects:
//! floating, maximized, a drag, a resize from the border, the operation of
//! a seat, the close button of a window that does not close, and the tags of
//! a child window. wm/window.zig and wm/seat.zig apply them.

pub const floating = @import("window/floating.zig");
pub const maximize = @import("window/maximize.zig");
pub const drag = @import("window/drag.zig");
pub const border_resize = @import("window/border_resize.zig");
pub const pointer_op = @import("window/pointer_op.zig");
pub const force_close = @import("window/force_close.zig");
pub const child = @import("window/child.zig");

test {
    _ = floating;
    _ = maximize;
    _ = drag;
    _ = border_resize;
    _ = pointer_op;
    _ = force_close;
    _ = child;
}
