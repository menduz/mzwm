//! The functions of gtk4-layer-shell that the menus of the tray use
//! (tray/menu_window.zig), declared by hand from gtk4-layer-shell.h. kwm
//! links the system library gtk4-layer-shell-0 before wayland-client and
//! before GTK (build.zig): the library replaces functions of
//! libwayland-client to put a GTK window on the layer shell.
//!
//! `gtk_layer_init_for_window` must run before the window is realized:
//! before `present`.

const gtk = @import("gtk");

pub const Layer = enum(c_uint) {
    background = 0,
    bottom = 1,
    top = 2,
    overlay = 3,
};

pub const Edge = enum(c_uint) {
    left = 0,
    right = 1,
    top = 2,
    bottom = 3,
};

pub const KeyboardMode = enum(c_uint) {
    none = 0,
    exclusive = 1,
    on_demand = 2,
};

pub extern fn gtk_layer_is_supported() c_int;
pub extern fn gtk_layer_init_for_window(window: *gtk.Window) void;
pub extern fn gtk_layer_set_namespace(window: *gtk.Window, name_space: [*:0]const u8) void;
pub extern fn gtk_layer_set_layer(window: *gtk.Window, layer: Layer) void;
pub extern fn gtk_layer_set_anchor(window: *gtk.Window, edge: Edge, anchor_to_edge: c_int) void;
pub extern fn gtk_layer_set_margin(window: *gtk.Window, edge: Edge, margin_size: c_int) void;
pub extern fn gtk_layer_set_exclusive_zone(window: *gtk.Window, exclusive_zone: c_int) void;
pub extern fn gtk_layer_set_keyboard_mode(window: *gtk.Window, mode: KeyboardMode) void;
