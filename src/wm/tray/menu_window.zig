//! The window of a menu: a native GTK 4 menu (a GtkPopoverMenu of a GMenu
//! model), the popup of a small window of kwm on the overlay layer at the
//! place of a tray item or of a notification (FEATURES.md TR8). GTK draws
//! it as every menu of the theme that kwm follows (gtk.apply_theme): kwm
//! sets no color, no size and no margin. The rows of lib.tray.menu_rows
//! become the model: an entry is an item, a heading opens a submenu with the
//! deeper rows, a separator starts a section. One window at a time.
//! menu.zig gives the rows and gets the choice back through `Callbacks`.
//!
//! The keyboard: the layer surface takes the keyboard (exclusive) while it
//! shows, and the popover takes it from there. Escape, a click outside the
//! menu or the end of the keyboard close the popover; the popover tells it
//! with "closed".

const std = @import("std");
const log = std.log.scoped(.tray_menu);

const glib = @import("glib");
const gobject = @import("gobject");
const gio = @import("gio");
const gdk = @import("gdk");
const gtk = @import("gtk");

const layer_shell = @import("../gtk_layer_shell.zig");
const gtk_loop = @import("../gtk.zig");
const Context = @import("../context.zig");
const menu_rows = @import("lib").tray.menu_rows;
const Row = menu_rows.Row;
pub const Place = @import("menu.zig").Place;

const ctx = Context.get();

/// The callbacks of menu.zig. They can close the window.
pub const Callbacks = struct {
    /// The user chose the row at `index` of the rows of `open`.
    chosen: *const fn (index: usize) void,
    /// The menu closed without a choice: Escape, a click outside it, the
    /// keyboard left it, or the compositor closed it.
    dismissed: *const fn () void,
};

/// The name of the action group of the items: "kwm.r<index of the row>".
const group_name = "kwm";

const Window = struct {
    arena: std.heap.ArenaAllocator,
    window: *gtk.Window,
    popover: *gtk.PopoverMenu,
    /// The row that the user chose, for the end of the popover.
    choice: ?usize = null,
    /// The popover closed: the callback runs from an idle source of GLib,
    /// out of the signal of GTK, because it destroys the window.
    closing: bool = false,
};

var current: ?*Window = null;
var callbacks: Callbacks = undefined;


/// Show the rows at `place`. `mnemonics`: the labels have the "_" of a
/// mnemonic before a letter, as the labels of a dbusmenu.
pub fn open(title: []const u8, rows: []const Row, place: Place, mnemonics: bool, cb: Callbacks) !void {
    close();
    if (!gtk_loop.ready()) return error.NoGtk;
    if (layer_shell.gtk_layer_is_supported() == 0) return error.NoLayerShell;
    callbacks = cb;

    const w = try ctx.gpa.create(Window);
    errdefer ctx.gpa.destroy(w);
    w.* = .{ .arena = .init(ctx.gpa), .window = undefined, .popover = undefined };
    errdefer w.arena.deinit();
    const a = w.arena.allocator();

    // The window: one pixel at the place of the menu, the parent of the
    // popover. The popover is a popup of this layer surface.
    const window = gtk.Window.new();
    errdefer window.destroy();
    w.window = window;
    layer_shell.gtk_layer_init_for_window(window);
    layer_shell.gtk_layer_set_namespace(window, "kwm-menu");
    layer_shell.gtk_layer_set_layer(window, .overlay);
    layer_shell.gtk_layer_set_keyboard_mode(window, .exclusive);
    // The margins are from the edges of the output, not from the bar.
    layer_shell.gtk_layer_set_exclusive_zone(window, -1);
    const right = place.right < place.x;
    if (right) {
        // The icon is nearer to the right edge: the menu ends at the right
        // edge of the icon, so it stays on the output.
        layer_shell.gtk_layer_set_anchor(window, .right, 1);
        layer_shell.gtk_layer_set_margin(window, .right, place.right);
    } else {
        layer_shell.gtk_layer_set_anchor(window, .left, 1);
        layer_shell.gtk_layer_set_margin(window, .left, place.x);
    }
    if (place.bottom) |bottom| {
        layer_shell.gtk_layer_set_anchor(window, .bottom, 1);
        layer_shell.gtk_layer_set_margin(window, .bottom, bottom);
    } else {
        layer_shell.gtk_layer_set_anchor(window, .top, 1);
        layer_shell.gtk_layer_set_margin(window, .top, place.y);
    }
    window.setTitle(try a.dupeSentinel(u8, title, 0));
    window.setDecorated(0);
    window.setResizable(0);
    window.setDefaultSize(1, 1);
    window.as(gtk.Widget).addCssClass("kwm-menu");
    const anchor = gtk.Box.new(.horizontal, 0);
    anchor.as(gtk.Widget).setSizeRequest(1, 1);
    window.setChild(anchor.as(gtk.Widget));

    // The model and the actions of the items.
    const group = gio.SimpleActionGroup.new();
    defer group.as(gobject.Object).unref();
    const model = try menu_of(a, group, rows, 0, rows.len, mnemonics);
    defer model.as(gobject.Object).unref();
    window.as(gtk.Widget).insertActionGroup(group_name, group.as(gio.ActionGroup));

    // The popover: a menu of the theme, below a top bar (above a bottom
    // bar), starting at the left edge of the icon or ending at its right
    // edge. Submenus open beside it (nested), as in a menu of Windows.
    const popover = gtk.PopoverMenu.newFromModelFull(model.as(gio.MenuModel), .{ .nested = true });
    w.popover = popover;
    const p = popover.as(gtk.Popover);
    p.setHasArrow(0);
    // No grab of the popup: river gives the keyboard to the layer surface
    // and to its popup, and a grab of the popup took the keys from both.
    // kwm closes the menu at a click on a window or on the bar, and when
    // the keyboard leaves it (menu.zig).
    p.setAutohide(0);
    p.setPosition(if (place.bottom != null) .top else .bottom);
    popover.as(gtk.Widget).setHalign(if (right) .end else .start);
    popover.as(gtk.Widget).setParent(anchor.as(gtk.Widget));
    _ = gtk.Popover.signals.closed.connect(p, ?*anyopaque, on_closed, null, .{});
    // The keyboard: river gives it to the layer surface (exclusive), and
    // the popup of the popover gets no grab of its own; the window forwards
    // the keys to the popover, whose menu then moves as every GTK menu.
    const keys = gtk.EventControllerKey.new();
    _ = gtk.EventControllerKey.signals.key_pressed.connect(keys, ?*anyopaque, on_key_pressed, null, .{});
    _ = gtk.EventControllerKey.signals.key_released.connect(keys, ?*anyopaque, on_key_released, null, .{});
    window.as(gtk.Widget).addController(keys.as(gtk.EventController));
    _ = gtk.Window.signals.close_request.connect(window, ?*anyopaque, on_close_request, null, .{});

    // The popover pops up when the layer surface shows: a popup needs a
    // mapped parent.
    _ = gtk.Widget.signals.map.connect(anchor.as(gtk.Widget), ?*anyopaque, on_map, null, .{});

    current = w;
    window.present();
    log.debug("the menu window shows: {} rows", .{rows.len});
}


/// The window maps: the popover pops up when its surface enters an output,
/// so GTK knows the size of the output for the size of the menu.
fn on_map(_: *gtk.Widget, _: ?*anyopaque) callconv(.c) void {
    const w = current orelse return;
    const surface = w.window.as(gtk.Native).getSurface() orelse return;
    _ = gdk.Surface.signals.enter_monitor.connect(surface, ?*anyopaque, on_enter_monitor, null, .{});
}

fn on_enter_monitor(_: *gdk.Surface, _: *gdk.Monitor, _: ?*anyopaque) callconv(.c) void {
    const w = current orelse return;
    if (w.popover.as(gtk.Widget).getVisible() != 0) return;
    log.debug("the menu window is on an output: the popover pops up", .{});
    w.popover.as(gtk.Popover).popup();
}


/// Close the window, if it shows. No callback.
pub fn close() void {
    const w = current orelse return;
    current = null;
    w.popover.as(gtk.Widget).unparent();
    w.window.destroy();
    w.arena.deinit();
    ctx.gpa.destroy(w);
}


/// True while a window shows.
pub fn is_open() bool {
    return current != null;
}


// The model.

/// The GMenu of the rows `rows[start..end]` of the depth of `rows[start]`:
/// an item for each entry, a submenu for each heading with the deeper rows
/// below it, a new section at each separator.
fn menu_of(a: std.mem.Allocator, group: *gio.SimpleActionGroup, rows: []const Row, start: usize, end: usize, mnemonics: bool) !*gio.Menu {
    const menu = gio.Menu.new();
    var section = gio.Menu.new();
    var i = start;
    while (i < end) {
        const row = rows[i];
        switch (row.kind) {
            .separator => {
                menu.appendSection(null, section.as(gio.MenuModel));
                section.as(gobject.Object).unref();
                section = gio.Menu.new();
                i += 1;
            },
            .heading => {
                const next = menu_rows.submenu_end(rows, i);
                const submenu = try menu_of(a, group, rows, i + 1, next, mnemonics);
                defer submenu.as(gobject.Object).unref();
                section.appendSubmenu(try menu_rows.mnemonic_label(a, row.label, mnemonics), submenu.as(gio.MenuModel));
                i = next;
            },
            .entry => {
                try append_entry(a, group, section, row, i, mnemonics);
                i += 1;
            },
        }
    }
    menu.appendSection(null, section.as(gio.MenuModel));
    section.as(gobject.Object).unref();
    return menu;
}


/// The item of the entry `row` at `index`, with its action "kwm.r<index>":
/// a check entry has a boolean state, a radio entry a string state ("on"
/// or "off") and the target "on", so GTK draws their state; a disabled
/// entry has a disabled action.
fn append_entry(a: std.mem.Allocator, group: *gio.SimpleActionGroup, menu: *gio.Menu, row: Row, index: usize, mnemonics: bool) !void {
    const name = try std.fmt.allocPrintSentinel(a, "r{}", .{index}, 0);
    const action = switch (row.toggle_type) {
        .none => gio.SimpleAction.new(name, null),
        .checkmark => gio.SimpleAction.newStateful(name, null, glib.Variant.newBoolean(@intFromBool(row.on))),
        .radio => gio.SimpleAction.newStateful(name, glib.VariantType.new("s"), glib.Variant.newString(if (row.on) "on" else "off")),
    };
    defer action.as(gobject.Object).unref();
    action.setEnabled(@intFromBool(row.enabled));
    const data = try a.create(usize);
    data.* = index;
    _ = gio.SimpleAction.signals.activate.connect(action, *usize, on_activate, data, .{});
    // A check entry: GTK changes the state at a click; the item tells the
    // dbusmenu, so the state of the menu stays the one of the item.
    _ = gio.SimpleAction.signals.change_state.connect(action, *usize, on_change_state, data, .{});
    group.as(gio.ActionMap).addAction(action.as(gio.Action));

    const detailed = if (row.toggle_type == .radio)
        try std.fmt.allocPrintSentinel(a, "{s}.{s}::on", .{ group_name, name }, 0)
    else
        try std.fmt.allocPrintSentinel(a, "{s}.{s}", .{ group_name, name }, 0);
    const item = gio.MenuItem.new(try menu_rows.mnemonic_label(a, row.label, mnemonics), detailed);
    defer item.as(gobject.Object).unref();
    if (row.icon_name.len > 0) {
        const icon = gio.ThemedIcon.new(try a.dupeSentinel(u8, row.icon_name, 0));
        defer icon.as(gobject.Object).unref();
        item.setAttributeValue("icon", icon.as(gio.Icon).serialize());
    }
    menu.appendItem(item);
}


// The signals. A callback can close the window: it runs from an idle
// source, after the signal of GTK.

fn on_activate(_: *gio.SimpleAction, _: ?*glib.Variant, index: *usize) callconv(.c) void {
    const w = current orelse return;
    w.choice = index.*;
}

fn on_change_state(_: *gio.SimpleAction, _: ?*glib.Variant, index: *usize) callconv(.c) void {
    const w = current orelse return;
    w.choice = index.*;
    w.popover.as(gtk.Popover).popdown();
}

fn on_key_pressed(keys: *gtk.EventControllerKey, _: c_uint, _: c_uint, _: gdk.ModifierType, _: ?*anyopaque) callconv(.c) c_int {
    const w = current orelse return 0;
    return keys.forward(w.popover.as(gtk.Widget));
}

fn on_key_released(keys: *gtk.EventControllerKey, _: c_uint, _: c_uint, _: gdk.ModifierType, _: ?*anyopaque) callconv(.c) void {
    const w = current orelse return;
    _ = keys.forward(w.popover.as(gtk.Widget));
}

fn on_closed(_: *gtk.Popover, _: ?*anyopaque) callconv(.c) void {
    const w = current orelse return;
    if (w.closing) return;
    w.closing = true;
    _ = glib.idleAddOnce(&finish, null);
}

/// After the popover closed: the choice, or no choice.
fn finish(_: ?*anyopaque) callconv(.c) void {
    const w = current orelse return;
    if (w.choice) |index| {
        log.debug("chosen: row {}", .{index});
        callbacks.chosen(index);
    } else {
        callbacks.dismissed();
    }
}

/// The compositor closed the layer surface, for example with its output.
fn on_close_request(window: *gtk.Window, _: ?*anyopaque) callconv(.c) c_int {
    if (current) |w| {
        if (w.window == window) callbacks.dismissed();
    }
    return 1;
}
