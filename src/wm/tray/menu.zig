//! The menu of a tray item (com.canonical.dbusmenu), in a window of kwm
//! (FEATURES.md TR8). There is one menu at a time.
//!
//! kwm gets the layout of the menu from the item, makes the rows of
//! lib.tray.menu_rows from it (a submenu is a heading that cannot be
//! chosen, with its entries indented below it), and shows them in a GTK
//! window on the overlay layer at the place of the icon (menu_window.zig).
//! When the user chooses a row, kwm sends the event "clicked" for that
//! entry to the item, then "closed". `choose` shows rows that kwm gives, for
//! example the actions of a notification, in the same window.

const std = @import("std");
const mem = std.mem;
const log = std.log.scoped(.tray_menu);

const sd = @import("../sd_bus.zig");
const Context = @import("../context.zig");
const menu_rows = @import("lib").tray.menu_rows;
const Node = menu_rows.Node;
const Row = menu_rows.Row;
const menu_window = @import("menu_window.zig");

const ctx = Context.get();

const menu_interface = "com.canonical.dbusmenu";

/// Where the menu shows: the position of the icon in logical pixels of its
/// output. `x` is the left edge of the icon, `y` is the edge of the bar
/// below a top bar or above a bottom bar, and `right` is the distance from
/// the right edge of the icon to the right edge of the output. The menu
/// starts at the left edge of the icon, or ends at its right edge when the
/// icon is nearer to the right edge of the output.
pub const Place = struct {
    x: i32,
    y: i32,
    right: i32,
    /// For a bottom bar: the distance from the bottom edge of the output to
    /// `y`. The menu then ends at `y`. null: the menu starts at `y`.
    bottom: ?i32 = null,
};

/// A menu of rows that kwm gives (`choose`), not of a tray item: the
/// callback gets the index of the chosen row, or null.
pub const Choice = struct {
    callback: *const fn (cookie: u32, row: ?usize) void,
    cookie: u32,
};

const Menu = struct {
    arena: std.heap.ArenaAllocator,
    bus: *sd.Bus,
    /// A menu of `choose`, not of a tray item.
    choice: ?Choice = null,
    service: [:0]const u8,
    path: [:0]const u8,
    title: []const u8,
    place: Place,
    slot: ?*sd.Slot = null,
    /// The slots of AboutToShow of the empty submenus.
    submenu_slots: std.ArrayList(*sd.Slot) = .empty,
    /// AboutToShow calls of empty submenus that did not reply yet.
    pending: usize = 0,
    /// The layout was read again after AboutToShow of the empty submenus.
    refreshed: bool = false,
    root: Node = .{ .id = 0 },
    /// The rows of the window, in its order.
    rows: std.ArrayList(Row) = .empty,
};

var menu: ?*Menu = null;
/// The number of menus that opened. Refer to `opened`.
var open_count: u32 = 0;


/// Show the menu at `path` of the item at `service`.
pub fn open(bus: *sd.Bus, service: []const u8, path: []const u8, title: []const u8, place: Place) void {
    close();
    open_count +%= 1;
    start(bus, service, path, title, place) catch |err| {
        log.err("open the menu of {s} failed: {}", .{ service, err });
        close();
    };
}


/// A value that changes each time that a menu opens. Compare the values
/// before and after a click to know if the click opened a menu.
pub fn opened() u32 {
    return open_count;
}


/// True when the menu of the item at `service` shows.
pub fn is_open(service: []const u8) bool {
    const m = menu orelse return false;
    return mem.eql(u8, m.service, service);
}


/// Close the menu without a choice: send "closed" to the item, then close
/// the window. kwm does this when the user clicks a different window,
/// focuses a different window, or goes to a different output; the window
/// does it at Escape and when the keyboard leaves it.
pub fn dismiss() void {
    const m = menu orelse return;
    log.debug("{s}: dismiss the menu", .{ m.service });
    if (m.choice) |c| {
        close();
        c.callback(c.cookie, null);
        return;
    }
    send_event(m, 0, "closed");
    close();
}


/// Show `rows` in a menu with the title `title`. The callback of `choice`
/// gets the index of the chosen row, or null without a choice.
pub fn choose(title: []const u8, rows: []const []const u8, place: Place, choice: Choice) void {
    close();
    open_count +%= 1;
    start_choice(title, rows, place, choice) catch |err| {
        log.err("open the menu {s} failed: {}", .{ title, err });
        close();
        choice.callback(choice.cookie, null);
    };
}


fn start_choice(title: []const u8, rows: []const []const u8, place: Place, choice: Choice) !void {
    if (rows.len == 0) return error.NoRows;
    const m = try ctx.gpa.create(Menu);
    m.* = .{
        .arena = .init(ctx.gpa),
        .bus = undefined,
        .choice = choice,
        .service = "",
        .path = "",
        .title = "",
        .place = place,
    };
    menu = m;
    const a = m.arena.allocator();
    m.title = try a.dupe(u8, title);
    for (rows, 0..) |row, i| {
        try m.rows.append(ctx.gpa, .{ .kind = .entry, .id = @intCast(i), .label = try a.dupe(u8, row) });
    }
    try menu_window.open(m.title, m.rows.items, m.place, false, callbacks);
    log.info("the menu {s} shows: {} rows", .{ m.title, m.rows.items.len });
}


/// Close the window and forget the menu.
pub fn close() void {
    const m = menu orelse return;
    menu = null;
    menu_window.close();
    log.info("the menu closed", .{});
    _ = sd.sd_bus_slot_unref(m.slot);
    for (m.submenu_slots.items) |slot| _ = sd.sd_bus_slot_unref(slot);
    m.submenu_slots.deinit(ctx.gpa);
    m.rows.deinit(ctx.gpa);
    m.arena.deinit();
    ctx.gpa.destroy(m);
}


// The window.

const callbacks: menu_window.Callbacks = .{
    .chosen = on_chosen,
    .dismissed = dismiss,
};


/// The user chose the row at `index`: send "clicked" for its entry, then
/// "closed". For a menu of `choose`, call its callback.
fn on_chosen(index: usize) void {
    const m = menu orelse return;
    if (m.choice) |c| {
        const row: ?usize = if (menu_rows.choosable(m.rows.items, index)) index else null;
        close();
        c.callback(c.cookie, row);
        return;
    }
    if (menu_rows.choosable(m.rows.items, index)) {
        const id = m.rows.items[index].id;
        log.debug("{s}: clicked {}", .{ m.service, id });
        send_event(m, id, "clicked");
    }
    send_event(m, 0, "closed");
    close();
}


fn send_event(m: *Menu, id: i32, event: [:0]const u8) void {
    _ = sd.sd_bus_call_method_async(
        m.bus, null, m.service, m.path, menu_interface, "Event",
        null, null, "isvu", @as(c_int, id), event.ptr, "i", @as(c_int, 0), @as(u32, 0),
    );
}


/// Show the rows of the tree in the window.
fn show(m: *Menu) !void {
    try menu_rows.rows(&m.rows, ctx.gpa, &m.root, 0);
    if (m.rows.items.len == 0) {
        log.info("{s}: the menu is empty", .{ m.service });
        close();
        return;
    }
    try menu_window.open(m.title, m.rows.items, m.place, true, callbacks);
    log.info("{s}: the menu shows: {} rows", .{ m.service, m.rows.items.len });
}


// The dbusmenu of the item.

fn start(bus: *sd.Bus, service: []const u8, path: []const u8, title: []const u8, place: Place) !void {
    const m = try ctx.gpa.create(Menu);
    m.* = .{
        .arena = .init(ctx.gpa),
        .bus = bus,
        .service = "",
        .path = "",
        .title = "",
        .place = place,
    };
    menu = m;
    const a = m.arena.allocator();
    m.service = try a.dupeSentinel(u8, service, 0);
    m.path = try a.dupeSentinel(u8, path, 0);
    m.title = try a.dupe(u8, title);

    // The item can fill the menu now. Errors do not matter.
    _ = try sd.check(sd.sd_bus_call_method_async(
        bus, &m.slot, m.service, m.path, menu_interface, "AboutToShow",
        on_about_to_show_root, m, "i", @as(c_int, 0),
    ), "AboutToShow");
}


/// The menu of a callback, when it is still the current menu.
fn current(userdata: ?*anyopaque) ?*Menu {
    const m: *Menu = @ptrCast(@alignCast(userdata orelse return null));
    return if (menu == m) m else null;
}


fn on_about_to_show_root(_: *sd.Message, userdata: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    const m = current(userdata) orelse return 0;
    m.slot = sd.sd_bus_slot_unref(m.slot);
    get_layout(m);
    return 0;
}


fn get_layout(m: *Menu) void {
    _ = sd.check(sd.sd_bus_call_method_async(
        m.bus, &m.slot, m.service, m.path, menu_interface, "GetLayout",
        on_layout, m, "iias", @as(c_int, 0), @as(c_int, -1), @as(c_int, 0),
    ), "GetLayout") catch close();
}


fn on_layout(msg: *sd.Message, userdata: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    const m = current(userdata) orelse return 0;
    m.slot = sd.sd_bus_slot_unref(m.slot);
    if (sd.sd_bus_message_get_error(msg)) |err| {
        log.warn("{s}: GetLayout failed: {s}", .{ m.service, err.message orelse err.name orelse "" });
        close();
        return 0;
    }
    read_layout(msg, m) catch |err| {
        log.warn("{s}: read the menu failed: {}", .{ m.service, err });
        close();
        return 0;
    };

    // Some items fill a submenu only after AboutToShow of that submenu.
    if (!m.refreshed) {
        m.refreshed = true;
        about_to_show_empty(m, &m.root);
        if (m.pending > 0) return 0;
    }
    show(m) catch |err| {
        log.err("{s}: show the menu failed: {}", .{ m.service, err });
        close();
    };
    return 0;
}


fn about_to_show_empty(m: *Menu, node: *const Node) void {
    for (node.children) |*child| {
        if (child.submenu and child.children.len == 0 and child.visible) {
            var slot: ?*sd.Slot = null;
            const rc = sd.sd_bus_call_method_async(
                m.bus, &slot, m.service, m.path, menu_interface, "AboutToShow",
                on_about_to_show_submenu, m, "i", @as(c_int, child.id),
            );
            if (rc >= 0) {
                m.submenu_slots.append(ctx.gpa, slot.?) catch {
                    _ = sd.sd_bus_slot_unref(slot);
                    continue;
                };
                m.pending += 1;
            }
        }
        about_to_show_empty(m, child);
    }
}


fn on_about_to_show_submenu(_: *sd.Message, userdata: ?*anyopaque, _: *sd.Error) callconv(.c) c_int {
    const m = current(userdata) orelse return 0;
    m.pending -= 1;
    if (m.pending == 0) {
        for (m.submenu_slots.items) |slot| _ = sd.sd_bus_slot_unref(slot);
        m.submenu_slots.clearRetainingCapacity();
        get_layout(m);
    }
    return 0;
}


// The layout: u(ia{sv}av).

fn read_layout(msg: *sd.Message, m: *Menu) !void {
    var revision: u32 = 0;
    _ = try sd.check(sd.sd_bus_message_read_basic(msg, 'u', @ptrCast(&revision)), "read u");
    _ = try sd.check(sd.sd_bus_message_enter_container(msg, 'r', "ia{sv}av"), "enter (ia{sv}av)");
    m.root = try read_node(msg, m.arena.allocator());
    _ = try sd.check(sd.sd_bus_message_exit_container(msg), "exit (ia{sv}av)");
}


fn read_node(msg: *sd.Message, a: mem.Allocator) !Node {
    var node: Node = .{ .id = 0 };
    _ = try sd.check(sd.sd_bus_message_read_basic(msg, 'i', @ptrCast(&node.id)), "read i");

    _ = try sd.check(sd.sd_bus_message_enter_container(msg, 'a', "{sv}"), "enter a{sv}");
    while (try sd.check(sd.sd_bus_message_enter_container(msg, 'e', "sv"), "enter {sv}") > 0) {
        var key_z: ?[*:0]const u8 = null;
        _ = try sd.check(sd.sd_bus_message_read_basic(msg, 's', @ptrCast(&key_z)), "read key");
        const key = mem.span(key_z orelse "");
        var contents: ?[*:0]const u8 = null;
        _ = try sd.check(sd.sd_bus_message_peek_type(msg, null, &contents), "peek");
        const signature = mem.span(contents orelse "");

        if (mem.eql(u8, signature, "s")) {
            var value_z: ?[*:0]const u8 = null;
            _ = try sd.check(sd.sd_bus_message_read(msg, "v", "s", &value_z), "read s");
            const value = mem.span(value_z orelse "");
            if (mem.eql(u8, key, "label")) {
                node.label = try a.dupe(u8, value);
            } else if (mem.eql(u8, key, "icon-name")) {
                node.icon_name = try a.dupe(u8, value);
            } else if (mem.eql(u8, key, "type")) {
                node.separator = mem.eql(u8, value, "separator");
            } else if (mem.eql(u8, key, "children-display")) {
                node.submenu = mem.eql(u8, value, "submenu");
            } else if (mem.eql(u8, key, "toggle-type")) {
                node.toggle_type =
                    if (mem.eql(u8, value, "checkmark")) .checkmark
                    else if (mem.eql(u8, value, "radio")) .radio
                    else .none;
            }
        } else if (mem.eql(u8, signature, "b")) {
            var value: c_int = 0;
            _ = try sd.check(sd.sd_bus_message_read(msg, "v", "b", &value), "read b");
            if (mem.eql(u8, key, "enabled")) node.enabled = value != 0;
            if (mem.eql(u8, key, "visible")) node.visible = value != 0;
        } else if (mem.eql(u8, signature, "i") and mem.eql(u8, key, "toggle-state")) {
            _ = try sd.check(sd.sd_bus_message_read(msg, "v", "i", &node.toggle_state), "read i");
        } else {
            _ = try sd.check(sd.sd_bus_message_skip(msg, "v"), "skip v");
        }
        _ = try sd.check(sd.sd_bus_message_exit_container(msg), "exit {sv}");
    }
    _ = try sd.check(sd.sd_bus_message_exit_container(msg), "exit a{sv}");

    var children: std.ArrayList(Node) = .empty;
    _ = try sd.check(sd.sd_bus_message_enter_container(msg, 'a', "v"), "enter av");
    while (try sd.check(sd.sd_bus_message_enter_container(msg, 'v', "(ia{sv}av)"), "enter v") > 0) {
        _ = try sd.check(sd.sd_bus_message_enter_container(msg, 'r', "ia{sv}av"), "enter (ia{sv}av)");
        try children.append(a, try read_node(msg, a));
        _ = try sd.check(sd.sd_bus_message_exit_container(msg), "exit (ia{sv}av)");
        _ = try sd.check(sd.sd_bus_message_exit_container(msg), "exit v");
    }
    _ = try sd.check(sd.sd_bus_message_exit_container(msg), "exit av");
    node.children = children.items;
    if (node.children.len > 0) node.submenu = true;
    return node;
}
