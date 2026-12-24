//! The notifications, without Wayland objects: the constants of
//! doc/dunst.md, the queues, the text, the buttons, the progress bar, the
//! frame and the colors. wm/notify.zig is the server on the bus and draws
//! them. proofs/dunst-queue/ is a model of the queues.

pub const constants = @import("notify/constants.zig");
pub const queue = @import("notify/queue.zig");
pub const text = @import("notify/text.zig");
pub const buttons = @import("notify/buttons.zig");
pub const progress = @import("notify/progress.zig");
pub const frame = @import("notify/frame.zig");
pub const colors = @import("notify/colors.zig");

test {
    _ = constants;
    _ = queue;
    _ = text;
    _ = buttons;
    _ = progress;
    _ = frame;
    _ = colors;
}
