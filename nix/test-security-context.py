# A Wayland socket with a security context (wp_security_context_v1), as the
# sandbox launcher of mzde makes for a sandbox: the engine "mzde.sandboxes"
# and the app ID of the sandbox. The compositor accepts clients on the socket
# while this program runs.
#
# Usage: test-security-context.py <socket path> <app id> <ready file>
#        test-security-context.py --has-global <interface>
#
# The first form writes "ready" to <ready file> when the compositor accepts
# clients on <socket path>, and stops at SIGTERM. The second form exits with
# 0 if the compositor has the global <interface>, else 1.
import os
import signal
import socket
import sys

from pywayland.client import Display
from kwm_test_protocols.security_context_v1 import WpSecurityContextManagerV1


def globals_of(display):
    registry = display.get_registry()
    found = {}

    def on_global(_registry, name, interface, version):
        found[interface] = (name, version)

    registry.dispatcher["global"] = on_global
    display.roundtrip()
    return registry, found


display = Display()
display.connect()

if sys.argv[1] == "--has-global":
    _, found = globals_of(display)
    # os._exit: pywayland can crash when Python destroys its objects at
    # exit.
    os._exit(0 if sys.argv[2] in found else 1)

path, app_id, ready = sys.argv[1:4]
registry, found = globals_of(display)
name, _ = found["wp_security_context_manager_v1"]
manager = registry.bind(name, WpSecurityContextManagerV1, 1)

listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
listener.bind(path)
listener.listen()
close_r, close_w = os.pipe()

context = manager.create_listener(listener.fileno(), close_r)
context.set_sandbox_engine("mzde.sandboxes")
context.set_app_id(app_id)
context.set_instance_id(f"{app_id}-{os.getpid()}")
context.commit()
context.destroy()
display.roundtrip()

# The compositor has its own copies of the socket and of the read end. It
# accepts clients until close_w closes.
listener.close()
os.close(close_r)
with open(ready, "w") as f:
    f.write("ready")

signal.signal(signal.SIGTERM, lambda *_: os._exit(0))
while True:
    signal.pause()
