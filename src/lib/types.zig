//! The types that the rules of kwm share, without Wayland objects. The
//! files of lib and of wm use them; wm/types.zig adds the types with Wayland
//! objects and exports these again.

/// A button of the pointer: the codes of the Linux input events.
pub const Button = enum(u32) {
    none = 0,
    left = 0x110,
    right = 0x111,
    middle = 0x112,
    side = 0x113,
    extra = 0x114,
    forward = 0x115,
    back = 0x116,
    task = 0x117,
};

pub const Direction = enum {
    forward,
    reverse,
};

pub const BarArea = enum {
    tags,
    mode,
    layout,
    title,
    status,
};

pub const LayoutMasterLocation = enum {
    left,
    right,
    top,
    bottom,
};

pub const WindowAttachMode = enum {
    top,
    bottom,
    stack_top,
    above_focused,
    below_focused,
};

pub const WindowIterSkip = enum {
    none,
    floating,
    nonfloating,
};
