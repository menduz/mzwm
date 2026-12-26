# Tests the restart key of the river fork (river/WmRestart.zig): river
# itself runs the command of RIVER_WM_RESTART_COMMAND at Super+Ctrl+Alt+F12,
# also while the window manager hangs (here kwm is stopped with SIGSTOP and
# handles no key). Ctrl+Alt+F12 without Super stays the key of a VT. Run it
# with the environment of `kwm-test-wm-restart` in tests.nix, with the river
# fork:
#
#   nix/build-once.sh checks.x86_64-linux.wm-restart --override-input river git+file://$PWD/../river
#
# Usage: kwm-test-wm-restart
set -euo pipefail

TEST_NAME=wm-restart

restart_log=$(mktemp)
export RIVER_WM_RESTART_COMMAND="echo restart >>$restart_log"

# shellcheck source=test-lib.sh
source "$TEST_LIB"
trap 'rm -f "$restart_log"; cleanup' EXIT

start_input
open a
expect_state a "activated=1" "a window shows with the focus"

restarts() {
  grep -c restart "$restart_log" || true
}

chord() {
  local code
  for code in "$@"; do input "key $code down"; done
  for ((i = $#; i >= 1; i--)); do input "key ${!i} up"; done
}
F12=88

# The built-in keys of river read the modifiers of the keyboard only from
# its modifiers event: a virtual keyboard sends them (test-input.py mods).
# Ctrl+Alt+F12: the key of a VT (no session in the headless backend), not
# the restart.
input "mods 12"
chord $F12
input "mods 0"
sleep 1
if [ "$(restarts)" -eq 0 ]; then
  echo "ok: Ctrl+Alt+F12 does not restart the window manager"
else
  echo "FAIL: Ctrl+Alt+F12 ran the restart command"
  failed=1
fi

# kwm hangs: river runs the command at Super+Ctrl+Alt+F12.
# The package of kwm runs a wrapper: the process is .kwm-wrapped.
kwm_pid=$(pgrep -x -- '\.?kwm(-wrapped)?' | head -1 || true)
if [ -z "$kwm_pid" ]; then
  echo "FAIL: no process of kwm"
  exit 1
fi
kill -STOP "$kwm_pid"
input "mods 76"
chord $F12
input "mods 0"
for _ in $(seq 50); do
  [ "$(restarts)" -ge 1 ] && break
  sleep 0.1
done
if [ "$(restarts)" -eq 1 ]; then
  echo "ok: Super+Ctrl+Alt+F12 runs the restart command while kwm hangs"
else
  echo "FAIL: Super+Ctrl+Alt+F12 runs the restart command while kwm hangs ($(restarts) runs)"
  failed=1
fi
kill -CONT "$kwm_pid"

if [ "$failed" -ne 0 ]; then
  echo "kwm-test-$TEST_NAME: FAILED" >&2
  grep -E "restart|VT" "$work/river.log" | tail -20 >&2
  exit 1
fi
echo "kwm-test-$TEST_NAME: passed"
