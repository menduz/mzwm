//! The labels of the keyboard hints, without Wayland objects (KH4, KH5,
//! KH6). proofs/hints/ is a model of this file: `tab_labels` is
//! `tab_labels` of Model.v, `grid` is `grid`, `matching` is `matching`.
//! `zig build test` runs the tests below.
//!
//! The tabs get digits (KH4): with 10 tabs or fewer, one digit each in the
//! order of reading of their panes; else the digit of the pane, and the
//! digit of the place for a pane with more tabs. The other elements, and
//! the tabs without a digit, get keys of the key grid (KH5): 3 rows of 10
//! keys, and the cell of the output in the same row and column. With 30
//! elements or fewer, each one has one key: the owner of a cell (the first
//! element in the order of priority) has its key, the others the free key
//! nearest to their cell. With more elements, a cell with more elements is
//! the first key of each, and the labels continue in its own grid. No label
//! starts another label (KH6), thus a label needs no key to end it.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;
const Allocator = mem.Allocator;


/// The keys of the key grid: 3 rows of 10.
pub const keys = 30;
pub const cols = 10;
pub const rows = 3;
/// The keys of the digit row: 1 to 9, then 0.
pub const digits = 10;
/// The levels of the grids. Below the last one, a cell is smaller than a
/// pixel, and the grids cannot separate the elements in it.
pub const depth = 4;
/// The most keys of a label: the levels, and the numbering of up to 30^3
/// elements with the same center.
pub const max_len = depth + 3;
/// The most elements with a label.
pub const max_elements = 27000;


/// The kinds of the elements, in the order of their priority (KH3).
pub const Kind = enum(u8) {
    tab,
    title_button,
    widget,
    notification,
    bar,
};

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
};

pub const Element = struct {
    kind: Kind,
    /// The place of the element on the output.
    rect: Rect,
    /// A tab: its pane (an ID of the caller), the top left corner of the
    /// pane for the order of reading, and the place of the tab in the pane.
    pane: u32 = 0,
    pane_x: i32 = 0,
    pane_y: i32 = 0,
    place: u32 = 0,
};

pub const Label = struct {
    /// The keys are digits (KH4), else keys of the key grid (KH5).
    digits: bool = false,
    len: u8 = 0,
    keys: [max_len]u8 = @splat(0),

    pub fn slice(self: *const Label) []const u8 {
        return self.keys[0..self.len];
    }

    fn push(self: Label, key: u8) Label {
        var l = self;
        l.keys[l.len] = key;
        l.len += 1;
        return l;
    }
};

/// The characters of the keys: the digit row and the key grid
/// (`hints.keys`, by rows).
pub const Alphabet = struct {
    digits: []const u8 = "1234567890",
    grid: []const u8 = "qwertyuiopasdfghjkl;zxcvbnm,./",

    pub fn char(self: Alphabet, label: *const Label, i: usize) u8 {
        return if (label.digits) self.digits[label.keys[i]] else self.grid[label.keys[i]];
    }

    /// The label as the hint shows it: the keys in capitals (KH7).
    pub fn text(self: Alphabet, label: *const Label, buf: *[max_len]u8) []const u8 {
        for (0..label.len) |i| buf[i] = std.ascii.toUpper(self.char(label, i));
        return buf[0..label.len];
    }
};

pub const Match = enum { no, prefix, exact };

/// Does the label start with the typed keys? The case of a key does not
/// change it (KH7).
pub fn match(alphabet: Alphabet, label: *const Label, typed: []const u8) Match {
    if (typed.len > label.len) return .no;
    for (typed, 0..) |c, i| {
        if (std.ascii.toLower(c) != std.ascii.toLower(alphabet.char(label, i))) return .no;
    }
    return if (typed.len == label.len) .exact else .prefix;
}


/// The labels of `elements` on the output `area`, in `out` (one for each
/// element). An element after `max_elements` gets no label (len 0).
pub fn assign(gpa: Allocator, area: Rect, elements: []const Element, out: []Label) !void {
    std.debug.assert(out.len == elements.len);
    @memset(out, .{});
    const n = @min(elements.len, max_elements);

    var letters: std.ArrayList(u32) = .empty;
    defer letters.deinit(gpa);
    try tab_labels(gpa, elements[0..n], out, &letters);

    // The other elements after the tabs without a digit, in the order of
    // priority: the kind, then the order of reading.
    const rest_start = letters.items.len;
    for (elements[0..n], 0..) |e, i| {
        if (e.kind != .tab) try letters.append(gpa, @intCast(i));
    }
    const Ctx = struct {
        elements: []const Element,
        fn less(c: @This(), a: u32, b: u32) bool {
            const ea = c.elements[a];
            const eb = c.elements[b];
            if (ea.kind != eb.kind) return @intFromEnum(ea.kind) < @intFromEnum(eb.kind);
            if (ea.rect.y != eb.rect.y) return ea.rect.y < eb.rect.y;
            if (ea.rect.x != eb.rect.x) return ea.rect.x < eb.rect.x;
            return a < b;
        }
    };
    mem.sort(u32, letters.items[rest_start..], Ctx{ .elements = elements }, Ctx.less);

    const paths = try gpa.alloc([depth]u8, n);
    defer gpa.free(paths);
    for (elements[0..n], paths) |e, *p| p.* = path(area, e.rect);

    var g: Grid = .{ .gpa = gpa, .paths = paths, .out = out };
    try g.grid(letters.items, 0, depth, .{});
}


// ---------- The tabs (KH4) ----------

const Pane = struct {
    id: u32,
    x: i32,
    y: i32,
    /// The tabs: indices of the elements, in the order of their places.
    tabs: std.ArrayList(u32) = .empty,
};

/// The digit labels of the tabs; the tabs without a digit go to `rest`, in
/// their order.
fn tab_labels(gpa: Allocator, elements: []const Element, out: []Label, rest: *std.ArrayList(u32)) !void {
    var panes: std.ArrayList(Pane) = .empty;
    defer {
        for (panes.items) |*p| p.tabs.deinit(gpa);
        panes.deinit(gpa);
    }
    var total: usize = 0;
    for (elements, 0..) |e, i| {
        if (e.kind != .tab) continue;
        total += 1;
        const pane = for (panes.items) |*p| {
            if (p.id == e.pane) break p;
        } else blk: {
            try panes.append(gpa, .{ .id = e.pane, .x = e.pane_x, .y = e.pane_y });
            break :blk &panes.items[panes.items.len - 1];
        };
        try pane.tabs.append(gpa, @intCast(i));
    }

    // The order of reading: the panes from the top, then from the left.
    mem.sort(Pane, panes.items, {}, struct {
        fn less(_: void, a: Pane, b: Pane) bool {
            if (a.y != b.y) return a.y < b.y;
            if (a.x != b.x) return a.x < b.x;
            return a.id < b.id;
        }
    }.less);
    for (panes.items) |p| {
        mem.sort(u32, p.tabs.items, elements, struct {
            fn less(es: []const Element, a: u32, b: u32) bool {
                if (es[a].place != es[b].place) return es[a].place < es[b].place;
                return a < b;
            }
        }.less);
    }

    // 10 tabs or fewer: the tab i has the digit i.
    if (total <= digits) {
        var i: u8 = 0;
        for (panes.items) |p| for (p.tabs.items) |t| {
            out[t] = (Label{ .digits = true }).push(i);
            i += 1;
        };
        return;
    }

    for (panes.items, 0..) |p, j| {
        if (j >= digits) {
            try rest.appendSlice(gpa, p.tabs.items);
        } else if (p.tabs.items.len == 1) {
            out[p.tabs.items[0]] = (Label{ .digits = true }).push(@intCast(j));
        } else {
            for (p.tabs.items, 0..) |t, place| {
                if (place < digits) {
                    out[t] = (Label{ .digits = true }).push(@intCast(j)).push(@intCast(place));
                } else {
                    try rest.append(gpa, t);
                }
            }
        }
    }
}


// ---------- The grid (KH5) ----------

/// The cells of the center of `r` in the grids of `area`: the cell of the
/// output, then the cell in that cell, and so on. A cell is row * 10 +
/// column, as the key of the key grid in the same place.
pub fn path(area: Rect, r: Rect) [depth]u8 {
    const w: i64 = @max(1, area.w);
    const h: i64 = @max(1, area.h);
    const cx: i64 = std.math.clamp(@as(i64, r.x) + @divFloor(r.w, 2) - area.x, 0, w - 1);
    const cy: i64 = std.math.clamp(@as(i64, r.y) + @divFloor(r.h, 2) - area.y, 0, h - 1);
    var p: [depth]u8 = undefined;
    var col_scale: i64 = 1;
    var row_scale: i64 = 1;
    for (&p) |*cell| {
        col_scale *= cols;
        row_scale *= rows;
        const col = @mod(@divFloor(cx * col_scale, w), cols);
        const row = @mod(@divFloor(cy * row_scale, h), rows);
        cell.* = @intCast(row * cols + col);
    }
    return p;
}

/// The distance of two keys on the key grid: rows and columns.
pub fn dist(a: u8, b: u8) u32 {
    const dr: u32 = @abs(@as(i32, a / cols) - @as(i32, b / cols));
    const dc: u32 = @abs(@as(i32, a % cols) - @as(i32, b % cols));
    return dr * dr + dc * dc;
}

/// The free key nearest to the cell `c`; the first one of the nearest.
fn nearest(c: u8, free: *const [keys]bool) ?u8 {
    var best: ?u8 = null;
    for (0..keys) |k| {
        if (!free[k]) continue;
        if (best == null or dist(c, @intCast(k)) < dist(c, best.?)) best = @intCast(k);
    }
    return best;
}

/// 30 elements or fewer, with their cells in the order of priority: one key
/// each. The owner of a cell has its key, the others the free key nearest
/// to their cell, in the order of priority.
pub fn matching(cells: []const u8, out: []u8) void {
    std.debug.assert(cells.len <= keys and out.len == cells.len);
    var free: [keys]bool = @splat(true);
    var owned: [keys]bool = @splat(false);
    for (cells) |c| free[c] = false;
    for (cells, out) |c, *o| {
        if (!owned[c]) {
            owned[c] = true;
            o.* = c;
        } else {
            const k = nearest(c, &free).?;
            free[k] = false;
            o.* = k;
        }
    }
}

/// The length of the labels of `n` elements that the grids cannot separate.
fn width(n: usize) u8 {
    var len: u8 = 1;
    var cap: usize = keys;
    while (n > cap) : (len += 1) cap *= keys;
    return len;
}

const Grid = struct {
    gpa: Allocator,
    paths: []const [depth]u8,
    out: []Label,

    fn cell(self: *const Grid, e: u32, level: u8) u8 {
        return if (level < depth) self.paths[e][level] else 0;
    }

    /// The labels of `es` (indices, in the order of priority) at the level
    /// `level` of their paths, after `prefix`.
    fn grid(self: *Grid, es: []const u32, level: u8, fuel: u8, prefix: Label) !void {
        if (es.len <= keys) {
            var cells: [keys]u8 = undefined;
            var ks: [keys]u8 = undefined;
            for (es, 0..) |e, i| cells[i] = self.cell(e, level);
            matching(cells[0..es.len], ks[0..es.len]);
            for (es, 0..) |e, i| self.out[e] = prefix.push(ks[i]);
            return;
        }
        if (fuel == 0) {
            // The grids cannot separate them: labels of one length.
            const w = width(es.len);
            for (es, 0..) |e, i| {
                var l = prefix;
                var rest = i;
                for (0..w) |_| {
                    l = l.push(@intCast(rest % keys));
                    rest /= keys;
                }
                self.out[e] = l;
            }
            return;
        }
        const first = self.cell(es[0], level);
        const one_cell = for (es) |e| {
            if (self.cell(e, level) != first) break false;
        } else true;
        if (one_cell) return self.grid(es, level + 1, fuel - 1, prefix);

        var group: std.ArrayList(u32) = .empty;
        defer group.deinit(self.gpa);
        for (0..keys) |k| {
            group.clearRetainingCapacity();
            for (es) |e| {
                if (self.cell(e, level) == k) try group.append(self.gpa, e);
            }
            if (group.items.len == 1) {
                self.out[group.items[0]] = prefix.push(@intCast(k));
            } else if (group.items.len > 1) {
                try self.grid(group.items, level + 1, fuel - 1, prefix.push(@intCast(k)));
            }
        }
    }
};


// ---------- Tests ----------

/// An element of the grid with the given path, as in Model.v: its center is
/// in the middle of the cell of the last level.
fn at(cells: []const u8) Element {
    // A grid of 10^4 x 3^4: each level of cells is one digit.
    var x: i32 = 0;
    var y: i32 = 0;
    for (0..depth) |d| {
        const c: i32 = if (d < cells.len) cells[d] else 0;
        x = x * cols + @mod(c, cols);
        y = y * rows + @divFloor(c, cols);
    }
    return .{ .kind = .widget, .rect = .{ .x = x, .y = y, .w = 1, .h = 1 } };
}

const test_area: Rect = .{ .x = 0, .y = 0, .w = 10000, .h = 81 };

fn expect_label(l: Label, is_digits: bool, ks: []const u8) !void {
    try testing.expectEqual(is_digits, l.digits);
    try testing.expectEqualSlices(u8, ks, l.slice());
}

test "the path of a center is its cell at each level" {
    try testing.expectEqualSlices(u8, &.{ 21, 0, 0, 0 }, &path(test_area, at(&.{21}).rect));
    try testing.expectEqualSlices(u8, &.{ 29, 3, 14, 0 }, &path(test_area, at(&.{ 29, 3, 14 }).rect));
    // A center out of the output is in the nearest cell.
    try testing.expectEqualSlices(u8, &.{ 29, 29, 29, 29 }, &path(test_area, .{ .x = 20000, .y = 100, .w = 2, .h = 2 }));
}

test "the distance counts rows and columns of the key grid" {
    try testing.expectEqual(1, dist(0, 10));
    try testing.expectEqual(1, dist(0, 1));
    try testing.expectEqual(2, dist(0, 11));
    try testing.expectEqual(4, dist(9, 29));
    try testing.expectEqual(85, dist(20, 9));
}

test "two elements in the cell of X: the second one gets the nearest free key (S)" {
    const es = [_]Element{ at(&.{ 21, 0 }), at(&.{ 21, 5 }), at(&.{10}) };
    var out: [3]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    try expect_label(out[0], false, &.{21});
    try expect_label(out[1], false, &.{11});
    try expect_label(out[2], false, &.{10});
}

test "31 elements: the cell with two elements is the first key of both" {
    var es: [31]Element = undefined;
    for (0..29) |i| es[i] = at(&.{@intCast(i)});
    es[29] = at(&.{ 29, 3 });
    es[30] = at(&.{ 29, 4 });
    var out: [31]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    for (0..29) |i| try expect_label(out[i], false, &.{@intCast(i)});
    try expect_label(out[29], false, &.{ 29, 3 });
    try expect_label(out[30], false, &.{ 29, 4 });
}

test "30 elements in one cell: one key each" {
    var es: [30]Element = @splat(at(&.{7}));
    var out: [30]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    for (out) |l| try testing.expectEqual(1, l.len);
}

test "30 elements, two in one cell: one key each, the second one gets the free key" {
    var es: [30]Element = undefined;
    for (0..29) |i| es[i] = at(&.{@intCast(i)});
    es[29] = at(&.{ 28, 5 });
    var out: [30]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    for (0..29) |i| try expect_label(out[i], false, &.{@intCast(i)});
    try expect_label(out[29], false, &.{29});
}

test "31 elements with the same center: labels of 2 keys (F01 of proofs/hints)" {
    var es: [31]Element = @splat(at(&.{ 5, 5, 5, 5 }));
    var out: [31]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    for (out, 0..) |l, i| try expect_label(l, false, &.{ @intCast(i % keys), @intCast(i / keys) });
}

fn tab(pane: u32, pane_x: i32, place: u32) Element {
    return .{ .kind = .tab, .rect = .{ .x = pane_x + @as(i32, @intCast(place)) * 100, .y = 0, .w = 90, .h = 20 }, .pane = pane, .pane_x = pane_x, .place = place };
}

test "three tabs in two panes: 1, 2, 3 in the order of reading" {
    // The pane on the right comes first in the list.
    const es = [_]Element{ tab(2, 500, 0), tab(1, 0, 1), tab(1, 0, 0) };
    var out: [3]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    try expect_label(out[2], true, &.{0});
    try expect_label(out[1], true, &.{1});
    try expect_label(out[0], true, &.{2});
}

test "the order of reading: the pane at the top right before the pane at the bottom left" {
    var top_right = tab(1, 900, 0);
    var bottom_left = tab(2, 0, 0);
    bottom_left.pane_y = 500;
    bottom_left.rect.y = 500;
    top_right.pane_y = 0;
    const es = [_]Element{ bottom_left, top_right };
    var out: [2]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    try expect_label(out[1], true, &.{0});
    try expect_label(out[0], true, &.{1});
}

test "10 tabs in two panes: one digit each" {
    var es: [10]Element = undefined;
    for (0..4) |i| es[i] = tab(1, 0, @intCast(i));
    for (0..6) |i| es[4 + i] = tab(2, 2000, @intCast(i));
    var out: [10]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    for (0..10) |i| try expect_label(out[i], true, &.{@intCast(i)});
}

test "11 tabs in two panes: the digit of the pane, then the place" {
    var es: [12]Element = undefined;
    es[0] = tab(1, 0, 0);
    for (0..11) |i| es[1 + i] = tab(2, 2000, @intCast(i));
    var out: [12]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    try expect_label(out[0], true, &.{0});
    for (0..10) |i| try expect_label(out[1 + i], true, &.{ 1, @intCast(i) });
    // The eleventh tab of the pane gets a key of the grid.
    try testing.expect(!out[11].digits and out[11].len == 1);
}

test "11 panes of one tab: the eleventh tab gets a key of the grid" {
    var es: [11]Element = undefined;
    for (0..11) |i| es[i] = tab(@intCast(i), @intCast(i * 900), 0);
    var out: [11]Label = undefined;
    try assign(testing.allocator, test_area, &es, &out);
    for (0..10) |i| try expect_label(out[i], true, &.{@intCast(i)});
    try testing.expect(!out[10].digits and out[10].len == 1);
}

test "the typed keys match a label without the case" {
    const a: Alphabet = .{};
    const l = (Label{}).push(23).push(10);
    try testing.expectEqual(Match.prefix, match(a, &l, ""));
    try testing.expectEqual(Match.prefix, match(a, &l, "V"));
    try testing.expectEqual(Match.exact, match(a, &l, "va"));
    try testing.expectEqual(Match.no, match(a, &l, "vs"));
    try testing.expectEqual(Match.no, match(a, &l, "vax"));
    var buf: [max_len]u8 = undefined;
    try testing.expectEqualStrings("VA", a.text(&l, &buf));
    const t = (Label{ .digits = true }).push(9);
    try testing.expectEqualStrings("0", a.text(&t, &buf));
}

fn starts(a: Label, b: Label) bool {
    if (a.digits != b.digits or a.len > b.len) return false;
    return mem.eql(u8, a.slice(), b.keys[0..a.len]);
}

test "random elements: each one has a label, and no label starts another one (KH6)" {
    var prng: std.Random.DefaultPrng = .init(0x6b68);
    const r = prng.random();
    const area: Rect = .{ .x = 0, .y = 0, .w = 1920, .h = 1080 };
    for (0..200) |round| {
        const n = r.uintLessThan(usize, if (round % 4 == 0) 400 else 60);
        const es = try testing.allocator.alloc(Element, n);
        defer testing.allocator.free(es);
        for (es) |*e| {
            const kind: Kind = @enumFromInt(r.uintLessThan(u8, 5));
            // Clusters: many elements near a few points.
            const cx: i32 = if (r.boolean()) 300 else r.intRangeLessThan(i32, 0, 1920);
            const cy: i32 = if (r.boolean()) 40 else r.intRangeLessThan(i32, 0, 1080);
            e.* = .{
                .kind = kind,
                .rect = .{ .x = cx + r.intRangeLessThan(i32, 0, 30), .y = cy + r.intRangeLessThan(i32, 0, 6), .w = 20, .h = 16 },
                .pane = r.uintLessThan(u32, 14),
                .place = r.uintLessThan(u32, 13),
            };
            e.pane_x = @intCast(e.pane * 100);
        }
        const out = try testing.allocator.alloc(Label, n);
        defer testing.allocator.free(out);
        try assign(testing.allocator, area, es, out);
        for (out, 0..) |a, i| {
            try testing.expect(a.len > 0);
            for (out, 0..) |b, j| {
                if (i != j) try testing.expect(!starts(a, b));
            }
        }
    }
}
