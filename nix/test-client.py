# A Wayland client for the tests of kwm. It shows one xdg-shell window and
# writes the last state that the compositor gives it to a file:
#
#     maximized=1 activated=1 keyboard=1 can_maximize=1 tiled=1 decoration=server width=1280 height=696
#
# activated is the xdg_toplevel state: river gives it to the window that river
# knows as focused. keyboard is 1 between wl_keyboard.enter and
# wl_keyboard.leave. The seat has a keyboard only with test-input.py. During a
# drag, wlroots drops the keyboard enter, thus the two values can differ.
# can_maximize is the maximize capability of xdg_toplevel.wm_capabilities
# (without the event, a window has all capabilities). tiled is 1 when the
# window has a tiled state: kwm gives it to a window that is not floating.
# decoration is the mode of xdg-decoration (none without --decoration).
#
# Usage: test-client.py <name> <state file> [--maximize] [--fixed] [--drag] [--decoration] [--hang]
#                       [--app-id=APP_ID] [--title=TITLE]
#
#   --app-id    the app-id of the window. The default is <name>.
#   --title     the title of the window. The default is <name>.
#   --maximize  ask to be maximized before the first commit. Chromium does this
#               when the last active window was maximized.
#   --fixed     set the same minimum and maximum size, 300x200. kwm makes such
#               a window floating.
#   --decoration  use xdg-decoration, and ask for client side decorations, as
#               Chromium does.
#   --drag      start a drag at a press of the pointer button on the window,
#               and stop when the drag ends. Brave does this when a tab goes
#               into another window: the window of the tab closes.
#   --hang      do not close at the close request, as a program that hangs.
#               Each request adds a line to <state file>.close.
#
# With TEST_CGROUP_DIR and TEST_SANDBOX in the environment, the client writes
# TEST_CGROUP_DIR/<pid>/cgroup before it connects: the cgroup of a process in
# the sandbox TEST_SANDBOX, for the test hook KWM_TEST_SANDBOX_PROC of kwm
# (refer to src/lib/sandbox.zig).
#
# SIGUSR1 asks to be maximized, SIGUSR2 asks to be unmaximized. The client
# stops at SIGTERM.
#
# The client reads commands from the FIFO <state file>.ctl, one per line
# (FEATURES.md AC, nix/test-activity.sh):
#
#   inhibit           hold an idle inhibitor on the surface (idle-inhibit-v1)
#   uninhibit         destroy it
#   activate TOKEN    xdg_activation_v1.activate of the window with TOKEN
#   activate-self     get a token of its own (xdg_activation_v1), then
#                     activate the window with it: not a token of kwm
#   export            export the toplevel (xdg-foreign-v2); the handle goes
#                     to <state file>.handle
import mmap
import os
import select
import signal
import sys

from pywayland.client import Display
from pywayland.protocol.wayland import WlCompositor, WlDataDeviceManager, WlSeat, WlShm
from pywayland.protocol.xdg_decoration_unstable_v1 import (
    ZxdgDecorationManagerV1,
    ZxdgToplevelDecorationV1,
)
from pywayland.protocol.xdg_shell import XdgToplevel, XdgWmBase
from pywayland.protocol.idle_inhibit_unstable_v1 import ZwpIdleInhibitManagerV1
from pywayland.protocol.xdg_activation_v1 import XdgActivationV1
from pywayland.protocol.xdg_foreign_unstable_v2 import ZxdgExporterV2

name, state_file = sys.argv[1], sys.argv[2]
flags = {arg for arg in sys.argv[3:] if "=" not in arg}
values = dict(arg.split("=", 1) for arg in sys.argv[3:] if "=" in arg)

if os.environ.get("TEST_CGROUP_DIR") and os.environ.get("TEST_SANDBOX"):
    cgroup_dir = os.path.join(os.environ["TEST_CGROUP_DIR"], str(os.getpid()))
    os.makedirs(cgroup_dir, exist_ok=True)
    with open(os.path.join(cgroup_dir, "cgroup"), "w") as f:
        f.write(
            "0::/user.slice/user-1000.slice/user@1000.service/app.slice"
            f"/sandbox-{os.environ['TEST_SANDBOX']}.slice/sandbox-{name}-{os.getpid()}.scope\n"
        )

display = Display()
display.connect()

globals_ = {}


def on_global(registry, id_, interface, version):
    if interface == "wl_compositor":
        globals_["compositor"] = registry.bind(id_, WlCompositor, 4)
    elif interface == "wl_shm":
        globals_["shm"] = registry.bind(id_, WlShm, 1)
    elif interface == "xdg_wm_base":
        # wm_capabilities comes with version 5.
        globals_["wm_base"] = registry.bind(id_, XdgWmBase, min(version, 5))
    elif interface == "zxdg_decoration_manager_v1":
        globals_["decoration_manager"] = registry.bind(id_, ZxdgDecorationManagerV1, 1)
    elif interface == "zwp_idle_inhibit_manager_v1":
        globals_["idle_inhibit_manager"] = registry.bind(id_, ZwpIdleInhibitManagerV1, 1)
    elif interface == "xdg_activation_v1":
        globals_["activation"] = registry.bind(id_, XdgActivationV1, 1)
    elif interface == "zxdg_exporter_v2":
        globals_["exporter"] = registry.bind(id_, ZxdgExporterV2, 1)
    elif interface == "wl_data_device_manager":
        globals_["data_device_manager"] = registry.bind(id_, WlDataDeviceManager, 3)
    elif interface == "wl_seat" and "seat" not in globals_:
        # Set the listener before the capabilities event comes.
        globals_["seat"] = registry.bind(id_, WlSeat, 5)
        globals_["seat"].dispatcher["capabilities"] = on_capabilities


# The objects of the seat. A Python reference keeps each one.
seat_objects = {}


def on_capabilities(seat, capabilities):
    if capabilities & WlSeat.capability.keyboard.value and "keyboard" not in seat_objects:
        keyboard = seat_objects["keyboard"] = seat.get_keyboard()
        keyboard.dispatcher["keymap"] = lambda keyboard, format_, fd, size: os.close(fd)
        keyboard.dispatcher["enter"] = lambda keyboard, serial, focus, keys: set_keyboard(True)
        keyboard.dispatcher["leave"] = lambda keyboard, serial, focus: set_keyboard(False)
    if "--drag" in flags and capabilities & WlSeat.capability.pointer.value and "pointer" not in seat_objects:
        pointer = seat_objects["pointer"] = seat.get_pointer()
        pointer.dispatcher["button"] = on_button


def set_keyboard(value):
    # The client has one surface, thus the event is for the window.
    current["keyboard"] = value
    write_state()


def on_button(pointer, serial, time, button, state):
    if state != 1 or "source" in seat_objects:
        return
    manager = globals_["data_device_manager"]
    source = seat_objects["source"] = manager.create_data_source()
    source.offer("text/plain")
    source.set_actions(WlDataDeviceManager.dnd_action.copy.value)
    # The drag ends without a target (cancelled) or after a drop: the window
    # closes.
    source.dispatcher["cancelled"] = lambda source: closed.append(True)
    source.dispatcher["dnd_finished"] = lambda source: closed.append(True)
    device = seat_objects["data_device"] = manager.get_data_device(globals_["seat"])
    device.start_drag(source, surface, None, serial)


registry = display.get_registry()
registry.dispatcher["global"] = on_global

display.roundtrip()

wm_base = globals_["wm_base"]
wm_base.dispatcher["ping"] = lambda base, serial: base.pong(serial)

surface = globals_["compositor"].create_surface()
xdg_surface = wm_base.get_xdg_surface(surface)
toplevel = xdg_surface.get_toplevel()
toplevel.set_app_id(values.get("--app-id", name))
toplevel.set_title(values.get("--title", name))
if "--fixed" in flags:
    toplevel.set_min_size(300, 200)
    toplevel.set_max_size(300, 200)
if "--maximize" in flags:
    toplevel.set_maximized()
if "--decoration" in flags:
    toplevel_decoration = globals_["decoration_manager"].get_toplevel_decoration(toplevel)
    toplevel_decoration.set_mode(ZxdgToplevelDecorationV1.mode.client_side.value)

    def on_decoration_configure(decoration, mode):
        pending["decoration"] = "server" if mode == ZxdgToplevelDecorationV1.mode.server_side.value else "client"

    toplevel_decoration.dispatcher["configure"] = on_decoration_configure

# The state of the last toplevel configure. xdg_surface.configure applies it.
pending = {
    "width": 0,
    "height": 0,
    "maximized": False,
    "activated": False,
    "tiled": False,
    "can_maximize": True,
    "decoration": "none",
}
# The state that the window has now.
current = {
    "width": 0,
    "height": 0,
    "maximized": False,
    "activated": False,
    "keyboard": False,
    "tiled": False,
    "can_maximize": True,
    "decoration": "none",
}
buffers = []


def write_state():
    # Before the first configure, the window has no state.
    if current["width"] == 0:
        return
    # Write a new file and rename it, thus a reader never sees half a line.
    tmp = state_file + ".tmp"
    with open(tmp, "w") as f:
        f.write(
            f"maximized={int(current['maximized'])} activated={int(current['activated'])} "
            f"keyboard={int(current['keyboard'])} can_maximize={int(current['can_maximize'])} "
            f"tiled={int(current['tiled'])} decoration={current['decoration']} "
            f"width={current['width']} height={current['height']}\n"
        )
    os.rename(tmp, state_file)


def on_toplevel_configure(toplevel, width, height, states):
    pending["width"] = width
    pending["height"] = height
    # The states are an array of uint32 values in the byte order of the host.
    values = [int.from_bytes(states[i : i + 4], sys.byteorder) for i in range(0, len(states), 4)]
    pending["maximized"] = XdgToplevel.state.maximized.value in values
    pending["activated"] = XdgToplevel.state.activated.value in values
    tiled_states = (
        XdgToplevel.state.tiled_left,
        XdgToplevel.state.tiled_right,
        XdgToplevel.state.tiled_top,
        XdgToplevel.state.tiled_bottom,
    )
    pending["tiled"] = any(state.value in values for state in tiled_states)


def on_wm_capabilities(toplevel, capabilities):
    # The capabilities stay until the next wm_capabilities event.
    values = [int.from_bytes(capabilities[i : i + 4], sys.byteorder) for i in range(0, len(capabilities), 4)]
    pending["can_maximize"] = XdgToplevel.wm_capabilities.maximize.value in values


def make_buffer(width, height):
    stride = width * 4
    size = stride * height
    fd = os.memfd_create("kwm-test-client")
    os.ftruncate(fd, size)
    data = mmap.mmap(fd, size)
    # #406080: no color of a title bar of kwm (refer to test-title-bar.sh).
    data.write(b"\x80\x60\x40\xff" * (width * height))
    pool = globals_["shm"].create_pool(fd, size)
    buffer = pool.create_buffer(0, width, height, stride, WlShm.format.argb8888.value)
    pool.destroy()
    os.close(fd)
    # Keep the memory until the client stops.
    buffers.append((buffer, data))
    return buffer


def on_surface_configure(xdg_surface, serial):
    xdg_surface.ack_configure(serial)
    width = pending["width"] or 300
    height = pending["height"] or 200
    surface.attach(make_buffer(width, height), 0, 0)
    surface.damage(0, 0, width, height)
    surface.commit()
    current.update(pending, width=width, height=height)
    write_state()


toplevel.dispatcher["configure"] = on_toplevel_configure
toplevel.dispatcher["wm_capabilities"] = on_wm_capabilities
# sys.exit in a callback of pywayland does not stop the client. The main loop
# stops after the dispatch.
closed = []
def on_close(toplevel):
    if "--hang" in flags:
        with open(state_file + ".close", "a") as f:
            f.write("close\n")
    else:
        closed.append(True)


toplevel.dispatcher["close"] = on_close
xdg_surface.dispatcher["configure"] = on_surface_configure
surface.commit()

requests = []
signal.signal(signal.SIGUSR1, lambda *_: requests.append("maximize"))
signal.signal(signal.SIGUSR2, lambda *_: requests.append("unmaximize"))
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

# The commands of the control FIFO. A Python reference keeps each object.
ctl_path = state_file + ".ctl"
# A window of the same name before this one left its FIFO.
if os.path.exists(ctl_path):
    os.unlink(ctl_path)
os.mkfifo(ctl_path)
ctl = os.open(ctl_path, os.O_RDONLY | os.O_NONBLOCK)
# A writer of our own keeps the FIFO open between the writers of the test.
ctl_keep = os.open(ctl_path, os.O_WRONLY)
ctl_buffer = b""
activity_objects = {}


def on_token_done(token_object, token):
    globals_["activation"].activate(token, surface)
    token_object.destroy()


def on_exported_handle(exported, handle):
    tmp = state_file + ".handle.tmp"
    with open(tmp, "w") as f:
        f.write(handle + "\n")
    os.rename(tmp, state_file + ".handle")


def run_command(line):
    words = line.split()
    if not words:
        return
    if words[0] == "inhibit":
        activity_objects["inhibitor"] = globals_["idle_inhibit_manager"].create_inhibitor(surface)
    elif words[0] == "uninhibit":
        inhibitor = activity_objects.pop("inhibitor", None)
        if inhibitor is not None:
            inhibitor.destroy()
    elif words[0] == "activate" and len(words) == 2:
        globals_["activation"].activate(words[1], surface)
    elif words[0] == "activate-self":
        token_object = activity_objects["token"] = globals_["activation"].get_activation_token()
        token_object.dispatcher["done"] = on_token_done
        token_object.set_surface(surface)
        token_object.commit()
    elif words[0] == "export":
        exported = activity_objects["exported"] = globals_["exporter"].export_toplevel(surface)
        exported.dispatcher["handle"] = on_exported_handle
    surface.commit()


fd = display.get_fd()
while True:
    while requests:
        if requests.pop(0) == "maximize":
            toplevel.set_maximized()
        else:
            toplevel.unset_maximized()
    display.flush()
    try:
        readable, _, _ = select.select([fd, ctl], [], [], 0.1)
    except InterruptedError:
        continue
    if ctl in readable:
        ctl_buffer += os.read(ctl, 4096)
        while b"\n" in ctl_buffer:
            line, ctl_buffer = ctl_buffer.split(b"\n", 1)
            run_command(line.decode())
        display.flush()
        readable = [r for r in readable if r != ctl]
    if readable and display.dispatch(block=True) == -1:
        sys.exit(1)
    if closed:
        # The finalizers of pywayland can crash after a drag. Stop without
        # them.
        display.flush()
        os._exit(0)
