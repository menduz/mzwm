const Self = @This();

pub const Type = enum {
    tile,
    grid,
    deck,
    scroller,
};

pub const Tile = @import("layout/tile.zig");
pub const Grid = @import("layout/grid.zig");
pub const Deck = @import("layout/deck.zig");
pub const Scroller = @import("layout/scroller.zig");

const Context = @import("context.zig");
const ctx = Context.get();


tile: Tile,
grid: Grid,
deck: Deck,
scroller: Scroller,


/// The outer gap for `n` tiled windows. With smart_gaps, one window fills the
/// output and has no outer gap.
pub fn outer_gap(gap: i32, n: usize) i32 {
    return if (ctx.cfg.smart_gaps and n == 1) 0 else gap;
}
