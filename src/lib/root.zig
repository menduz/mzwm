//! The logic of kwm without Wayland objects: the rules of the windows, the
//! layouts and the focus, the drawing of the decorations and of the
//! notifications, the colors of the themes, and the parsing of the files
//! that kwm reads. This module has no imports: a file here cannot use a
//! Wayland object, the configuration, a system call or a build option, and
//! the compiler refuses one. wm applies these rules in the Wayland files,
//! and the playground (src/playground/) compiles this module to
//! WebAssembly and draws with the same files: the browser shows the pixels
//! of kwm, with no copy of a function.
//!
//! A directory with a file of the same name beside it (`window.zig` and
//! `window/`) exports the files of the directory. `zig build test` runs the
//! tests of every file listed below.

pub const types = @import("types.zig");
pub const sandbox = @import("sandbox.zig");
pub const decoration = @import("decoration.zig");
pub const tabs = @import("tabs.zig");
pub const window = @import("window.zig");
pub const focus = @import("focus.zig");
pub const layout = @import("layout.zig");
pub const theme = @import("theme.zig");
pub const bar = @import("bar.zig");
pub const widgets = @import("widgets.zig");
pub const tray = @import("tray.zig");
pub const notify = @import("notify.zig");
pub const desktop_entry = @import("desktop_entry.zig");
pub const poll_timeout = @import("poll_timeout.zig");
pub const present = @import("present.zig");
pub const super_hold = @import("super_hold.zig");
pub const activity = @import("activity.zig");
pub const hints = @import("hints.zig");

test {
    _ = types;
    _ = sandbox;
    _ = decoration;
    _ = tabs;
    _ = window;
    _ = focus;
    _ = layout;
    _ = theme;
    _ = bar;
    _ = widgets;
    _ = tray;
    _ = notify;
    _ = desktop_entry;
    _ = poll_timeout;
    _ = present;
    _ = super_hold;
    _ = activity;
    _ = hints;
}
