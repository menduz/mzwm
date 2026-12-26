//! The window of a menu: a GTK 4 window on the overlay layer, at the place
//! of a tray item or of a notification, with one widget for each row of
//! lib.tray.menu_rows (FEATURES.md TR8). The look is the GTK theme that kwm
//! follows (gtk.apply_theme): kwm sets no color. The widgets have the CSS
//! nodes of a GTK menu (`popover.menu > contents`, `modelbutton`,
//! `label.title`), so the rules of the theme for its menus apply: the frame,
//! the sizes, the margins and the color of the item under the pointer. The
//! window also has the CSS class `kwm-menu` for the style sheet of the user.
//! One window at a time.
//! menu.zig gives the rows and gets the choice back through `Callbacks`.
//!
//! The keyboard: the layer surface takes the keyboard (exclusive) while it
//! shows. kwm requests the focus of its window in each manage sequence,
//! and river then gives an on-demand layer surface no keyboard. Escape
//! closes the menu, the arrow keys move the focus, Return chooses the row
//! with the focus, Alt with the letter of a mnemonic chooses that row.

const std = @import("std");
const log = std.log.scoped(.tray_menu);

const glib = @import("glib");
const gobject = @import("gobject");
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
    /// The menu closed without a choice: Escape, the keyboard left it, or
    /// the compositor closed it.
    dismissed: *const fn () void,
};

/// The indentation of the rows of a submenu, for each level, in pixels: in
/// the item, so the color of the item spans the menu.
const indent = 16;
const icon_size = 16;


/// A GTK class `Parent` whose widgets have the CSS node `css_name`: the
/// nodes of a GTK menu that the rules of a theme name (`popover`,
/// `contents`, `modelbutton`). Only the name changes.
fn Node(comptime ParentType: type, comptime type_name: [:0]const u8, comptime css_name: [:0]const u8) type {
    return extern struct {
        parent_instance: ParentType,

        pub const Parent = ParentType;
        const Self = @This();

        pub const getGObjectType = gobject.ext.defineClass(Self, .{
            .name = type_name,
            .classInit = &Class.init,
        });

        pub fn new() *Self {
            return gobject.ext.newInstance(Self, .{});
        }

        pub fn as(self: *Self, comptime T: type) *T {
            return gobject.ext.as(T, self);
        }

        pub const Class = extern struct {
            parent_class: ParentType.Class,

            pub const Instance = Self;

            fn init(class: *Class) callconv(.c) void {
                gtk.WidgetClass.setCssName(gobject.ext.as(gtk.WidgetClass, class), css_name);
            }

            pub fn as(class: *Class, comptime T: type) *T {
                return gobject.ext.as(T, class);
            }
        };
    };
}

/// The node `popover` (with the classes `menu` and `background`), its child
/// `contents`, and an item `modelbutton`.
const Popover = Node(gtk.Box, "KwmMenuPopover", "popover");
const Contents = Node(gtk.Box, "KwmMenuContents", "contents");
const ModelButton = Node(gtk.Button, "KwmMenuItem", "modelbutton");

const RowData = struct { index: usize };

const Window = struct {
    arena: std.heap.ArenaAllocator,
    window: *gtk.Window,
    /// The heads of the groups of the radio rows: a check button draws as
    /// a radio button only in a group. They are not in the window.
    radio_heads: std.ArrayList(*gtk.CheckButton) = .empty,
    /// The window had the keyboard once: when the keyboard leaves it, the
    /// menu closes.
    was_active: bool = false,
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
    w.* = .{ .arena = .init(ctx.gpa), .window = undefined };
    errdefer w.arena.deinit();
    errdefer for (w.radio_heads.items) |head| head.as(gobject.Object).unref();
    errdefer w.radio_heads.deinit(ctx.gpa);
    const a = w.arena.allocator();

    const window = gtk.Window.new();
    errdefer window.destroy();
    w.window = window;
    // Before the window is realized.
    layer_shell.gtk_layer_init_for_window(window);
    layer_shell.gtk_layer_set_namespace(window, "kwm-menu");
    layer_shell.gtk_layer_set_layer(window, .overlay);
    layer_shell.gtk_layer_set_keyboard_mode(window, .exclusive);
    // The margins are from the edges of the output, not from the bar.
    layer_shell.gtk_layer_set_exclusive_zone(window, -1);
    if (place.right < place.x) {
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
    window.as(gtk.Widget).addCssClass("kwm-menu");

    // The nodes of a GTK menu: popover.menu > contents > the items.
    const popover = Popover.new();
    popover.as(gtk.Widget).addCssClass("menu");
    popover.as(gtk.Widget).addCssClass("background");
    const box = Contents.new();
    box.as(gtk.Orientable).setOrientation(.vertical);
    var first: ?*gtk.Widget = null;
    for (rows, 0..) |row, i| {
        const widget = switch (row.kind) {
            .separator => separator(),
            .heading => try heading(w, row),
            .entry => try entry(w, row, i, mnemonics),
        };
        box.as(gtk.Box).append(widget);
        if (first == null and menu_rows.choosable(rows, i)) first = widget;
    }
    popover.as(gtk.Box).append(box.as(gtk.Widget));
    window.setChild(popover.as(gtk.Widget));

    const keys = gtk.EventControllerKey.new();
    _ = gtk.EventControllerKey.signals.key_pressed.connect(keys, ?*anyopaque, on_key, null, .{});
    window.as(gtk.Widget).addController(keys.as(gtk.EventController));
    _ = gobject.Object.signals.notify.connect(window, ?*anyopaque, on_active, null, .{ .detail = "is-active" });
    _ = gtk.Window.signals.close_request.connect(window, ?*anyopaque, on_close_request, null, .{});

    current = w;
    window.present();
    if (first) |f| _ = f.grabFocus();
}


/// Close the window, if it shows. No callback.
pub fn close() void {
    const w = current orelse return;
    current = null;
    w.window.destroy();
    for (w.radio_heads.items) |head| head.as(gobject.Object).unref();
    w.radio_heads.deinit(ctx.gpa);
    w.arena.deinit();
    ctx.gpa.destroy(w);
}


/// True while a window shows.
pub fn is_open() bool {
    return current != null;
}


// The widgets of the rows.

/// A separator: the theme gives its margins (`popover.menu separator`).
fn separator() *gtk.Widget {
    return gtk.Separator.new(.horizontal).as(gtk.Widget);
}


/// The name of a submenu: a label that cannot be chosen, the title of a
/// section of a GTK menu (`popover.menu label.title`), at the place of the
/// text of the items of its level.
fn heading(w: *Window, row: Row) !*gtk.Widget {
    const a = w.arena.allocator();
    const label = gtk.Label.new(try a.dupeSentinel(u8, try menu_rows.plain_label(a, row.label), 0));
    label.setXalign(0);
    const widget = label.as(gtk.Widget);
    widget.addCssClass("title");
    widget.setMarginStart(@intCast(row.depth * indent + title_start));
    widget.setMarginEnd(title_start);
    if (!row.enabled) widget.setSensitive(0);
    return widget;
}

/// The side padding of an item of the theme, about: a title starts where
/// the text of an item starts (`popover.menu modelbutton` of win-classic:
/// 6 px).
const title_start = 6;


/// An entry: an item of a GTK menu (`modelbutton`) with the state of a
/// check or radio entry, the icon and the label; the indentation of a
/// submenu is inside the item.
fn entry(w: *Window, row: Row, index: usize, mnemonics: bool) !*gtk.Widget {
    const a = w.arena.allocator();
    const button = ModelButton.new().as(gtk.Button);
    const line = gtk.Box.new(.horizontal, 6);
    line.as(gtk.Widget).setMarginStart(@intCast(row.depth * indent));

    switch (row.toggle_type) {
        .none => {},
        .checkmark, .radio => {
            const check = gtk.CheckButton.new();
            if (row.toggle_type == .radio) {
                // A group of its own: the state of each radio entry is
                // the one of the item, not of GTK.
                const head = gtk.CheckButton.new();
                _ = head.as(gobject.Object).refSink();
                try w.radio_heads.append(ctx.gpa, head);
                check.setGroup(head);
            }
            check.setActive(@intFromBool(row.on));
            // The button takes the pointer and the keyboard: the check
            // button only shows the state.
            check.as(gtk.Widget).setCanTarget(0);
            check.as(gtk.Widget).setCanFocus(0);
            line.append(check.as(gtk.Widget));
        },
    }
    if (row.icon_name.len > 0) {
        const image = gtk.Image.newFromIconName(try a.dupeSentinel(u8, row.icon_name, 0));
        image.setPixelSize(icon_size);
        line.append(image.as(gtk.Widget));
    }
    const label = gtk.Label.new(try a.dupeSentinel(u8, row.label, 0));
    label.setXalign(0);
    label.as(gtk.Widget).setHexpand(1);
    if (mnemonics) {
        // GTK reads the "_" as a dbusmenu writes it: "__" is one "_", and
        // the letter after one "_" is the mnemonic.
        label.setUseUnderline(1);
        label.setMnemonicWidget(button.as(gtk.Widget));
    }
    line.append(label.as(gtk.Widget));
    button.setChild(line.as(gtk.Widget));
    button.as(gtk.Widget).setSensitive(@intFromBool(row.enabled));

    const data = try a.create(RowData);
    data.* = .{ .index = index };
    _ = gtk.Button.signals.clicked.connect(button, *RowData, on_clicked, data, .{});

    // The item with the keyboard focus has the state selected, as the
    // active item of a GTK menu: the theme gives it the color of the item
    // under the pointer (`modelbutton:selected`). Only after a key: the
    // first item has the focus when the menu opens, without a color.
    const focus = gtk.EventControllerFocus.new();
    _ = gtk.EventControllerFocus.signals.enter.connect(focus, ?*anyopaque, on_focus_enter, null, .{});
    _ = gtk.EventControllerFocus.signals.leave.connect(focus, ?*anyopaque, on_focus_leave, null, .{});
    button.as(gtk.Widget).addController(focus.as(gtk.EventController));
    return button.as(gtk.Widget);
}


fn on_focus_enter(focus: *gtk.EventControllerFocus, _: ?*anyopaque) callconv(.c) void {
    const widget = focus.as(gtk.EventController).getWidget() orelse return;
    const w = current orelse return;
    if (w.window.getFocusVisible() == 0) return;
    widget.setStateFlags(.{ .selected = true }, 0);
}


fn on_focus_leave(focus: *gtk.EventControllerFocus, _: ?*anyopaque) callconv(.c) void {
    const widget = focus.as(gtk.EventController).getWidget() orelse return;
    widget.unsetStateFlags(.{ .selected = true });
}


// The signals. A callback can close the window: read the data first.

fn on_clicked(_: *gtk.Button, data: *RowData) callconv(.c) void {
    if (current == null) return;
    const index = data.index;
    callbacks.chosen(index);
}


fn on_key(_: *gtk.EventControllerKey, keyval: c_uint, _: c_uint, _: gdk.ModifierType, _: ?*anyopaque) callconv(.c) c_int {
    if (keyval != gdk.KEY_Escape) return 0;
    if (current != null) callbacks.dismissed();
    return 1;
}


/// The property is-active of the window: the keyboard of the layer surface.
/// When the keyboard leaves the menu, for example for a lock screen or
/// another layer surface that takes the keyboard, the menu closes.
fn on_active(window: *gtk.Window, _: *gobject.ParamSpec, _: ?*anyopaque) callconv(.c) void {
    const w = current orelse return;
    if (w.window != window) return;
    if (window.isActive() != 0) {
        w.was_active = true;
        return;
    }
    if (w.was_active) {
        log.debug("the keyboard left the menu", .{});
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
