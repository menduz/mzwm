# A screen locker for the tests of kwm: it locks the session with
# ext-session-lock-v1, and unlocks it when the fifo gives "unlock". river
# then sends session_locked and session_unlocked to kwm.
#
# Usage: test-lock.py <command fifo> <state file>
#
# The state file is "locked" after the event locked of the compositor, and
# "unlocked" after the unlock. The protocol modules come from tests.nix
# (kwm_test_protocols).
import sys

from pywayland.client import Display

from kwm_test_protocols.ext_session_lock_v1 import ExtSessionLockManagerV1

fifo, state_file = sys.argv[1], sys.argv[2]


def write(state):
    with open(state_file, "w") as f:
        f.write(state)


display = Display()
display.connect()
globals_ = {}


def on_global(registry, id_, interface, version):
    if interface == "ext_session_lock_manager_v1":
        globals_["manager"] = registry.bind(id_, ExtSessionLockManagerV1, 1)


registry = display.get_registry()
registry.dispatcher["global"] = on_global
display.roundtrip()

lock = globals_["manager"].lock()
events = []
lock.dispatcher["locked"] = lambda _lock: events.append("locked")
lock.dispatcher["finished"] = lambda _lock: events.append("finished")
while not events:
    display.dispatch(block=True)
if events[0] != "locked":
    write("finished")
    sys.exit(1)
write("locked")

with open(fifo) as commands:
    for line in commands:
        if line.strip() == "unlock":
            lock.unlock_and_destroy()
            display.roundtrip()
            write("unlocked")
            break
