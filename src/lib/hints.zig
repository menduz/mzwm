//! The keyboard hints, without Wayland objects (FEATURES.md KH): the labels
//! of the elements (labels.zig, proofs/hints/ is its model) and the boxes
//! of the hints (hint_box.zig). `zig build test` runs the tests of the
//! files below.

pub const labels = @import("hints/labels.zig");
pub const hint_box = @import("hints/hint_box.zig");

test {
    _ = labels;
    _ = hint_box;
}
