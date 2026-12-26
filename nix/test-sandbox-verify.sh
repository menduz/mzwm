# Tests that kwm verifies the sandbox of a window with two sources: the
# cgroup of the client and its Wayland security context. Refer to
# src/lib/sandbox.zig. Run it with the environment of
# `kwm-test-sandbox-verify` in tests.nix.
#
# In the test, all processes have the cgroup of the test: no sandbox slice.
# The window "host" connects to the socket of river: the two sources agree,
# and the window shows no name. The window "work" connects to a socket with
# the security context of the sandbox "work" (test-security-context.py): the
# cgroup does not agree, and the window shows the red warning "!!! work".
#
# With server side decorations, a window on the host is a tab of a host
# window of the host, with the tag "host" (FEATURES.md HW1, HW7), and a
# window with the warning is in no host window: it has the title bar of a
# window.
#
# A river without the protocol river_window_security_context_v1 gives no
# security contexts to kwm: then the window "work" shows no name, and the
# test checks that. Run the test with a river that has the protocol:
#
#   nix build path:.#checks.x86_64-linux.sandbox-verify --override-input river git+file://$PWD/../river
#
# Usage: kwm-test-sandbox-verify
#
# With TEST_SCREENSHOT_DIR, the test writes sandbox-verify.png there: the
# screen with the two windows.
set -euo pipefail

TEST_NAME=sandbox-verify

# shellcheck source=test-lib.sh
source "$TEST_LIB"

# expect_log <regex> <description>: the log of kwm has a line that matches.
expect_log() {
  for _ in $(seq 50); do
    if grep -qE "$1" "$work/river.log"; then
      echo "ok: $2"
      return
    fi
    sleep 0.1
  done
  echo "FAIL: $2 (no '$1' in the log)"
  failed=1
}

# red <png>: the number of pixels in the warning color, #ff0000.
red() {
  python3 - "$1" <<'PY'
import sys
from PIL import Image
data = Image.open(sys.argv[1]).convert("RGB").tobytes()
print(sum(1 for i in range(0, len(data), 3) if data[i:i + 3] == b"\xff\x00\x00"))
PY
}

has_protocol=0
if python3 "$TEST_SECURITY_CONTEXT" --has-global river_window_security_context_v1; then
  has_protocol=1
fi

open host
expect_state host "width=" "the window on the host has a configure"
grim "$work/host.png"
if [ "$(red "$work/host.png")" -eq 0 ]; then
  echo "ok: the window on the host shows no warning"
else
  echo "FAIL: the window on the host shows red"
  failed=1
fi

python3 "$TEST_SECURITY_CONTEXT" "$work/work.sock" work "$work/work.ready" &
pids+=("$!")
for _ in $(seq 50); do
  [ -s "$work/work.ready" ] && break
  sleep 0.1
done
if [ ! -s "$work/work.ready" ]; then
  echo "kwm-test-$TEST_NAME: test-security-context.py did not start" >&2
  exit 1
fi

WAYLAND_DISPLAY=$work/work.sock open work
expect_state work "width=" "the window of the security context has a configure"
sleep 1
grim "$work/sandbox-verify.png"
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/sandbox-verify.png" "$TEST_SCREENSHOT_DIR/"
fi
count=$(red "$work/sandbox-verify.png")

if [ "$has_protocol" -eq 1 ]; then
  if grep -q '!!! work: !!! kwm cannot verify the sandbox of this window' "$work/river.log"; then
    echo "ok: kwm finds that the cgroup and the security context do not agree"
  else
    echo "FAIL: kwm logs no warning for the window of the security context"
    failed=1
  fi
  # The label and the border of the window are red, also without the focus.
  if [ "$count" -gt 500 ]; then
    echo "ok: the window of the security context shows the red warning ($count pixels)"
  else
    echo "FAIL: the window of the security context shows $count red pixels"
    failed=1
  fi
else
  echo "note: river has no river_window_security_context_v1, kwm cannot verify"
  if [ "$count" -eq 0 ] && ! grep -q '!!! work' "$work/river.log"; then
    echo "ok: without the security context, the window on the host shows no name"
  else
    echo "FAIL: the window shows a warning ($count red pixels)"
    failed=1
  fi
fi

# With server side decorations: a window on the host is a tab of a host
# window of the host (HW1), with the tag "host" (HW7); a window with the
# warning is in no host window: no tab bar names it.
WAYLAND_DISPLAY=$work/work.sock open warned --decoration
expect_state warned " decoration=server " "the second window of the security context has server side decorations"
open plain --decoration
expect_state plain " decoration=server " "the window on the host has server side decorations"
expect_log "tag \(host\) at" "the tab bar of the window on the host has the tag host"
expect_log "tab [0-9]+ \(plain\) at" "the window on the host is a tab of a host window"
if [ "$has_protocol" -eq 1 ]; then
  sleep 1
  if grep -qE "tab [0-9]+ \(warned\) at" "$work/river.log"; then
    echo "FAIL: the window with the warning is a tab of a host window"
    failed=1
  else
    echo "ok: the window with the warning is in no host window"
  fi
fi

# Only the two windows of the security context have a warning.
warnings=$(grep -c 'kwm cannot verify the sandbox of this window' "$work/river.log" || true)
if [ "$warnings" -eq $((2 * has_protocol)) ]; then
  echo "ok: $warnings warnings in the log"
else
  echo "FAIL: $warnings warnings in the log, expected $((2 * has_protocol))"
  failed=1
fi

if [ "$failed" -ne 0 ]; then
  grep -E "sandbox|security|unreliable pid" "$work/river.log" | tail -30 >&2 || true
  exit 1
fi
