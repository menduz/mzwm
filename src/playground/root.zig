//! The playground of kwm: the look of kwm in a browser, drawn by the Zig of
//! kwm. This module compiles to WebAssembly (src/wasm/root.zig is the
//! root with the exports; `zig build playground` writes
//! playground/kwm-wasm.js) and to the native tests (`zig build test`). The
//! module lib (src/lib/, the files of kwm without Wayland objects) draws
//! the title bars (decoration/title_row.zig, tabs/tab_row.zig), the borders
//! (decoration/border_strips.zig), the colors (theme/palette.zig,
//! theme/themerc.zig), the mark of the tags (bar/tag_mark.zig) and the
//! notifications (notify/): the browser shows the pixels of kwm.
//!
//! - scene.zig: the windows and the notifications, and their JSON.
//! - split_tree.zig: the panes of a host window, a proposal.
//! - state.zig: the controls of the page, and their JSON.
//! - themes.zig: the colors of the GTK themes (xfwm4/themerc).
//! - font.zig: the glyphs, from the page (bitmap fonts) or a test font.
//! - canvas.zig: the pixels, the clip, the regions for the inspector.
//! - draw.zig: the screen.
//! - pointer.zig: the hover, the clicks, the drags and the drops.
//! - Playground (playground.zig): all of it together.

pub const scene = @import("scene.zig");
pub const split_tree = @import("split_tree.zig");
pub const state = @import("state.zig");
pub const themes = @import("themes.zig");
pub const font = @import("font.zig");
pub const canvas = @import("canvas.zig");
pub const draw = @import("draw.zig");
pub const pointer = @import("pointer.zig");
pub const Playground = @import("playground.zig");

test {
    _ = scene;
    _ = split_tree;
    _ = state;
    _ = themes;
    _ = font;
    _ = canvas;
    _ = draw;
    _ = pointer;
    _ = Playground;
}
