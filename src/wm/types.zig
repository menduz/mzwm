//! The types that the files of wm share: the Wayland objects of river that
//! kwm keeps, and the types of lib/types.zig.

const build_options = @import("build_options");

const wayland = @import("wayland");
const river = wayland.client.river;

pub const RiverInputs = if (build_options.kwim_enabled) struct {
    input_manager: ?*river.InputManagerV1 = null,
    libinput_config: ?*river.LibinputConfigV1 = null,
    xkb_config: ?*river.XkbConfigV1 = null,

    pub fn destroy(self: *const @This()) void {
        if (self.input_manager) |rwm_input_manager| rwm_input_manager.destroy();
        if (self.libinput_config) |rwm_libinput_config| rwm_libinput_config.destroy();
        if (self.xkb_config) |rwm_xkb_config| rwm_xkb_config.destroy();
    }
} else struct {};

pub const PlacePosition = union(enum) {
    top,
    bottom,
    above: *river.NodeV1,
    below: *river.NodeV1,
};

// The types without Wayland objects, from lib: the files of wm import only
// this file.
const lib_types = @import("lib").types;
pub const Button = lib_types.Button;
pub const Direction = lib_types.Direction;
pub const BarArea = lib_types.BarArea;
pub const LayoutMasterLocation = lib_types.LayoutMasterLocation;
pub const WindowAttachMode = lib_types.WindowAttachMode;
pub const WindowIterSkip = lib_types.WindowIterSkip;
