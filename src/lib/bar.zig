//! The bar, without Wayland objects: when the bar draws a change, the mark
//! of a selected tag, the menu of the layouts on a tag, and the colors and
//! the place of the tooltip of the bar. wm/bar.zig and wm/tooltip.zig draw
//! with them.

pub const update = @import("bar/update.zig");
pub const tag_mark = @import("bar/tag_mark.zig");
pub const tag_menu = @import("bar/tag_menu.zig");
pub const tooltip_line = @import("bar/tooltip_line.zig");
pub const tooltip_place = @import("bar/tooltip_place.zig");

test {
    _ = update;
    _ = tag_mark;
    _ = tag_menu;
    _ = tooltip_line;
    _ = tooltip_place;
}
