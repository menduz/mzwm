//! The playground of kwm: the look of kwm in a browser, drawn by the Zig of
//! kwm. This module compiles to WebAssembly (src/playground_wasm.zig is the
//! root with the exports; `zig build playground` writes
//! playground/kwm-wasm.js) and to the native tests (`zig build test`). The
//! files of src/kwm/ without Wayland objects draw the title bars
//! (title_row.zig, tab_row.zig), the borders (border_strips.zig), the colors
//! (palette.zig, themerc.zig), the mark of the tags (tag_mark.zig) and the
//! notifications (notify_*.zig): the browser shows the pixels of kwm.
//!
//! - scene.zig: the windows and the notifications, and their JSON.
//! - split_tree.zig: the panes of a host window, a proposal.
//! - state.zig: the controls of the page, and their JSON.
//! - themes.zig: the colors of the GTK themes (xfwm4/themerc).
//! - font.zig: the glyphs, from the page (bitmap fonts) or a test font.
//! - canvas.zig: the pixels, the clip, the regions for the inspector.
//! - draw.zig: the screen.
//! - pointer.zig: the hover, the clicks, the drags and the drops.
//! - Playground (playground/playground.zig): all of it together.

pub const scene = @import("playground/scene.zig");
pub const split_tree = @import("playground/split_tree.zig");
pub const state = @import("playground/state.zig");
pub const themes = @import("playground/themes.zig");
pub const font = @import("playground/font.zig");
pub const canvas = @import("playground/canvas.zig");
pub const draw = @import("playground/draw.zig");
pub const pointer = @import("playground/pointer.zig");
pub const Playground = @import("playground/playground.zig");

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
