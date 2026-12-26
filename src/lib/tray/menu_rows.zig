//! The rows of the menu of a tray item (dbusmenu), without Wayland objects
//! and without GTK. wm/tray/menu.zig reads the layout of the dbusmenu into
//! a tree of `Node` and gives it to `rows`; wm/tray/menu_window.zig makes
//! one GTK widget for each row. `zig build test` runs the tests below.
//!
//! The rules (FEATURES.md TR8): a submenu is a heading that cannot be
//! chosen, with its entries indented below it. A hidden entry and an empty
//! submenu have no row. A separator shows only between two rows of its
//! submenu: not first, not last, and not after another separator. A check
//! or radio entry keeps its state, a disabled entry stays disabled.

const std = @import("std");
const mem = std.mem;
const testing = std.testing;


pub const ToggleType = enum { none, checkmark, radio };

/// An entry of the dbusmenu tree, as GetLayout gives it.
pub const Node = struct {
    id: i32,
    label: []const u8 = "",
    icon_name: []const u8 = "",
    enabled: bool = true,
    visible: bool = true,
    separator: bool = false,
    submenu: bool = false,
    toggle_type: ToggleType = .none,
    /// 0 off, 1 on, -1 unknown.
    toggle_state: i32 = -1,
    children: []Node = &.{},
};

/// One row of the menu.
pub const Row = struct {
    pub const Kind = enum {
        /// An entry that the user can choose.
        entry,
        /// The name of a submenu. It cannot be chosen.
        heading,
        separator,
    };

    kind: Kind,
    /// The id of the entry of a row of the kind `entry`.
    id: i32 = 0,
    /// The number of submenus above the row.
    depth: usize = 0,
    label: []const u8 = "",
    icon_name: []const u8 = "",
    enabled: bool = true,
    toggle_type: ToggleType = .none,
    /// The state of a check or radio entry.
    on: bool = false,
};


/// Append the rows of the children of `node` to `out`, in their order.
/// `depth` is the number of submenus above the children.
pub fn rows(out: *std.ArrayList(Row), a: mem.Allocator, node: *const Node, depth: usize) mem.Allocator.Error!void {
    // A separator waits for the next row of this submenu: it shows only
    // between two rows.
    var pending_separator = false;
    var has_row = false;
    for (node.children) |*child| {
        if (!child.visible) continue;
        if (child.separator) {
            if (has_row) pending_separator = true;
            continue;
        }
        if (child.submenu) {
            // The rows of the submenu first: an empty submenu has no row.
            var sub: std.ArrayList(Row) = .empty;
            defer sub.deinit(a);
            try rows(&sub, a, child, depth + 1);
            if (sub.items.len == 0) continue;
            if (pending_separator) try out.append(a, .{ .kind = .separator, .depth = depth });
            try out.append(a, .{
                .kind = .heading,
                .id = child.id,
                .depth = depth,
                .label = child.label,
                .icon_name = child.icon_name,
                .enabled = child.enabled,
            });
            try out.appendSlice(a, sub.items);
        } else {
            if (pending_separator) try out.append(a, .{ .kind = .separator, .depth = depth });
            try out.append(a, .{
                .kind = .entry,
                .id = child.id,
                .depth = depth,
                .label = child.label,
                .icon_name = child.icon_name,
                .enabled = child.enabled,
                .toggle_type = child.toggle_type,
                .on = child.toggle_state == 1,
            });
        }
        pending_separator = false;
        has_row = true;
    }
}


/// True when a row of the kind `entry` is at `index`: a choice of the user.
pub fn choosable(list: []const Row, index: usize) bool {
    return index < list.len and list[index].kind == .entry and list[index].enabled;
}


/// The index after the rows of the submenu of the heading at `index`: the
/// rows below it that are deeper. A GTK menu model takes them as the
/// submenu of the heading (TR8).
pub fn submenu_end(list: []const Row, index: usize) usize {
    const depth = list[index].depth;
    var i = index + 1;
    while (i < list.len and list[i].depth > depth) : (i += 1) {}
    return i;
}


/// The label for GTK with its mnemonics: a label without mnemonics gets
/// "__" for each "_", so GTK shows it as it is.
pub fn mnemonic_label(a: mem.Allocator, label: []const u8, mnemonics: bool) mem.Allocator.Error![:0]const u8 {
    if (mnemonics) return a.dupeSentinel(u8, label, 0);
    var out: std.ArrayList(u8) = .empty;
    for (label) |c| {
        try out.append(a, c);
        if (c == '_') try out.append(a, '_');
    }
    return out.toOwnedSliceSentinel(a, 0);
}


/// The label without the "_" of a mnemonic, as a dbusmenu writes it: "__"
/// is one "_", one "_" before a letter is not shown. For a row that GTK
/// does not read with its mnemonics, for example a heading.
pub fn plain_label(a: mem.Allocator, label: []const u8) mem.Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < label.len) : (i += 1) {
        if (label[i] == '_') {
            if (i + 1 < label.len and label[i + 1] == '_') {
                try out.append(a, '_');
                i += 1;
            }
            continue;
        }
        try out.append(a, label[i]);
    }
    return out.items;
}


// Tests.

fn make(a: mem.Allocator, children: []const Node) !Node {
    return .{ .id = 0, .children = try a.dupe(Node, children) };
}

fn kinds(list: []const Row) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (list) |row| try out.append(testing.allocator, switch (row.kind) {
        .entry => 'e',
        .heading => 'h',
        .separator => '-',
    });
    return out.toOwnedSlice(testing.allocator);
}

test "rows: the entries in their order, with their values" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try make(a, &.{
        .{ .id = 1, .label = "Open", .icon_name = "document-open" },
        .{ .id = 2, .label = "Mute", .toggle_type = .checkmark, .toggle_state = 1 },
        .{ .id = 3, .label = "Quit", .enabled = false },
    });
    var list: std.ArrayList(Row) = .empty;
    try rows(&list, a, &root, 0);
    try testing.expectEqual(@as(usize, 3), list.items.len);
    try testing.expectEqual(Row.Kind.entry, list.items[0].kind);
    try testing.expectEqual(@as(i32, 1), list.items[0].id);
    try testing.expectEqualStrings("document-open", list.items[0].icon_name);
    try testing.expectEqual(ToggleType.checkmark, list.items[1].toggle_type);
    try testing.expect(list.items[1].on);
    try testing.expect(!list.items[2].enabled);
    try testing.expectEqual(@as(usize, 0), list.items[2].depth);
}

test "rows: a hidden entry has no row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try make(a, &.{
        .{ .id = 1, .label = "Shown" },
        .{ .id = 2, .label = "Hidden", .visible = false },
    });
    var list: std.ArrayList(Row) = .empty;
    try rows(&list, a, &root, 0);
    try testing.expectEqual(@as(usize, 1), list.items.len);
    try testing.expectEqual(@as(i32, 1), list.items[0].id);
}

test "rows: a submenu is a heading with its entries one level deeper" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const deep = try make(a, &.{ .{ .id = 21, .label = "Deep" } });
    const root = try make(a, &.{
        .{ .id = 1, .label = "Top" },
        .{ .id = 2, .label = "More", .submenu = true, .children = try a.dupe(Node, &.{
            .{ .id = 20, .label = "Inner" },
            .{ .id = 3, .label = "Deeper", .submenu = true, .children = deep.children },
        }) },
    });
    var list: std.ArrayList(Row) = .empty;
    try rows(&list, a, &root, 0);
    const k = try kinds(list.items);
    defer testing.allocator.free(k);
    try testing.expectEqualStrings("ehehe", k);
    try testing.expectEqual(@as(usize, 0), list.items[1].depth);
    try testing.expectEqualStrings("More", list.items[1].label);
    try testing.expectEqual(@as(usize, 1), list.items[2].depth);
    try testing.expectEqual(@as(usize, 1), list.items[3].depth);
    try testing.expectEqual(@as(usize, 2), list.items[4].depth);
    try testing.expectEqual(@as(i32, 21), list.items[4].id);
    // A heading cannot be chosen; an entry can.
    try testing.expect(!choosable(list.items, 1));
    try testing.expect(choosable(list.items, 2));
    try testing.expect(!choosable(list.items, 9));
}

test "rows: an empty submenu has no row, also when all its entries are hidden" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try make(a, &.{
        .{ .id = 1, .label = "Empty", .submenu = true },
        .{ .id = 2, .label = "Hidden inside", .submenu = true, .children = try a.dupe(Node, &.{
            .{ .id = 20, .label = "Hidden", .visible = false },
        }) },
        .{ .id = 3, .label = "Shown" },
    });
    var list: std.ArrayList(Row) = .empty;
    try rows(&list, a, &root, 0);
    try testing.expectEqual(@as(usize, 1), list.items.len);
    try testing.expectEqual(@as(i32, 3), list.items[0].id);
}

test "rows: a separator shows only between two rows of its submenu" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try make(a, &.{
        .{ .id = 1, .separator = true },
        .{ .id = 2, .label = "First" },
        .{ .id = 3, .separator = true },
        .{ .id = 4, .separator = true },
        .{ .id = 5, .label = "Hidden", .visible = false },
        .{ .id = 6, .label = "Second" },
        .{ .id = 7, .separator = true },
        .{ .id = 8, .label = "Empty", .submenu = true },
        .{ .id = 9, .separator = true },
    });
    var list: std.ArrayList(Row) = .empty;
    try rows(&list, a, &root, 0);
    const k = try kinds(list.items);
    defer testing.allocator.free(k);
    try testing.expectEqualStrings("e-e", k);
    try testing.expect(!choosable(list.items, 1));
}

test "rows: a separator before a submenu, and the separators of the submenu" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try make(a, &.{
        .{ .id = 1, .label = "First" },
        .{ .id = 2, .separator = true },
        .{ .id = 3, .label = "More", .submenu = true, .children = try a.dupe(Node, &.{
            .{ .id = 30, .separator = true },
            .{ .id = 31, .label = "A" },
            .{ .id = 32, .separator = true },
            .{ .id = 33, .label = "B" },
            .{ .id = 34, .separator = true },
        }) },
        .{ .id = 4, .label = "Last" },
    });
    var list: std.ArrayList(Row) = .empty;
    try rows(&list, a, &root, 0);
    const k = try kinds(list.items);
    defer testing.allocator.free(k);
    try testing.expectEqualStrings("e-he-ee", k);
    // The separator of the submenu is at the depth of the submenu, and the
    // entry after the submenu is at the top level again.
    try testing.expectEqual(@as(usize, 1), list.items[4].depth);
    try testing.expectEqual(@as(usize, 0), list.items[6].depth);
}

test "rows: a disabled entry cannot be chosen" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try make(a, &.{
        .{ .id = 1, .label = "Off", .enabled = false },
        .{ .id = 2, .label = "Radio", .toggle_type = .radio, .toggle_state = 0 },
    });
    var list: std.ArrayList(Row) = .empty;
    try rows(&list, a, &root, 0);
    try testing.expect(!choosable(list.items, 0));
    try testing.expect(choosable(list.items, 1));
    try testing.expectEqual(ToggleType.radio, list.items[1].toggle_type);
    try testing.expect(!list.items[1].on);
}

test "plain_label: the mnemonic goes, a double underscore is one" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("Open File", try plain_label(a, "_Open _File"));
    try testing.expectEqualStrings("snake_case", try plain_label(a, "snake__case"));
    try testing.expectEqualStrings("plain", try plain_label(a, "plain"));
    try testing.expectEqualStrings("end", try plain_label(a, "end_"));
}

test "submenu_end: the deeper rows after a heading" {
    const list = [_]Row{
        .{ .kind = .entry, .depth = 0 },
        .{ .kind = .heading, .depth = 0 },
        .{ .kind = .entry, .depth = 1 },
        .{ .kind = .heading, .depth = 1 },
        .{ .kind = .entry, .depth = 2 },
        .{ .kind = .separator, .depth = 1 },
        .{ .kind = .entry, .depth = 1 },
        .{ .kind = .entry, .depth = 0 },
    };
    try testing.expectEqual(@as(usize, 7), submenu_end(&list, 1));
    try testing.expectEqual(@as(usize, 5), submenu_end(&list, 3));
    try testing.expectEqual(@as(usize, 1), submenu_end(&list, 0));
}

test "mnemonic_label: a label without mnemonics keeps its underscores" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectEqualStrings("Open_file", try mnemonic_label(arena.allocator(), "Open_file", true));
    try testing.expectEqualStrings("a__b", try mnemonic_label(arena.allocator(), "a_b", false));
}
