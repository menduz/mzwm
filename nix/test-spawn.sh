# Tests that a process that kwm starts leaves no copy of kwm (CF7): the
# copies that kwm forks do not run the exit handlers of kwm, when the program
# starts and when it cannot start. test-spawn-preload.c gives kwm an exit
# handler that writes the process ID of a copy that runs it. Run it with the
# environment of `kwm-test-spawn` in tests.nix.
#
# Usage: kwm-test-spawn
set -euo pipefail

TEST_NAME=spawn

# config.def.zon with two other commands: Super+Shift+Return starts a program
# (spawn_shell), and Super+Return starts a program that does not exist
# (spawn: execve fails).
TEST_KWM_CONFIG=$(python3 - "$TEST_DEFAULT_CONFIG" <<'PY'
import sys

config = open(sys.argv[1]).read()
replacements = [
    ('.spawn_shell = .{ .cmd = "ghostty" }',
     '.spawn = .{ .argv = .{ "kwm-test-no-such-program" } }'),
    ('.spawn_shell = .{ .cmd = "ghostty --font-family=Terminus --font-family-bold=Terminus --font-family-italic=Terminus" }',
     '.spawn_shell = .{ .cmd = "touch $XDG_RUNTIME_DIR/spawned" }'),
]
for old, new in replacements:
    assert config.count(old) == 1, old
    config = config.replace(old, new)
print(config)
PY
)
# shellcheck disable=SC2016 # river expands the variable with sh -c.
TEST_KWM_COMMAND='LD_PRELOAD='"$TEST_SPAWN_PRELOAD"' KWM_TEST_EXIT_LOG=$XDG_RUNTIME_DIR/exit-handlers kwm -log-level debug'

# shellcheck source=test-lib.sh
source "$TEST_LIB"

exit_log=$XDG_RUNTIME_DIR/exit-handlers

kwm_pid=$(pgrep -f -n '^[^ ]*kwm(-wrapped)? -log-level' || true)
if [ -z "$kwm_pid" ]; then
  echo "kwm-test-spawn: kwm does not run" >&2
  cat "$work/river.log" >&2
  exit 1
fi
kwm_name=$(cat "/proc/$kwm_pid/comm")

# The test is valid only when kwm has the exit handler.
if [ "$(cat "$exit_log.kwm" 2>/dev/null)" = "$kwm_pid" ]; then
  echo "ok: kwm has the exit handler of the test"
else
  echo "kwm-test-spawn: kwm ($kwm_pid) does not have the exit handler (${exit_log}.kwm: $(cat "$exit_log.kwm" 2>/dev/null))" >&2
  exit 1
fi

# expect_no_handler <description>: no copy of kwm ran the exit handlers.
expect_no_handler() {
  if [ -s "$exit_log" ]; then
    echo "FAIL: $1 (copies of kwm ran the exit handlers: $(tr '\n' ' ' <"$exit_log"))"
    failed=1
  else
    echo "ok: $1"
  fi
}

# live_copies: the processes with the name of kwm, other than kwm, that run.
# A copy that exited and that kwm did not wait for yet (state Z) holds no
# file descriptor.
live_copies() {
  local pid
  for pid in $(pgrep -x "$kwm_name" || true); do
    [ "$pid" = "$kwm_pid" ] && continue
    [ "$(awk '{ print $3 }' "/proc/$pid/stat" 2>/dev/null)" = Z ] && continue
    echo "$pid"
  done
}

# expect_no_copy <description>: no copy of kwm runs.
expect_no_copy() {
  local copies
  copies=$(live_copies | tr '\n' ' ')
  if [ -z "$copies" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1 (copies of kwm that run: $copies)"
    failed=1
  fi
}

wtype -s 200 -M logo -M shift -s 100 -k Return -s 100 -m shift -m logo
for _ in $(seq 50); do
  [ -e "$XDG_RUNTIME_DIR/spawned" ] && break
  sleep 0.1
done
if [ -e "$XDG_RUNTIME_DIR/spawned" ]; then
  echo "ok: spawn_shell starts the program"
else
  echo "FAIL: spawn_shell starts the program (no $XDG_RUNTIME_DIR/spawned)"
  failed=1
fi
sleep 1
expect_no_handler "a program that starts: the copies of kwm exit without the exit handlers"
expect_no_copy "a program that starts: no copy of kwm stays"

wtype -s 200 -M logo -s 100 -k Return -s 100 -m logo
for _ in $(seq 50); do
  grep -q 'kwm: execve failed: ' "$work/river.log" && break
  sleep 0.1
done
if grep -q 'kwm: execve failed: FileNotFound' "$work/river.log"; then
  echo "ok: a program that does not exist: the copy writes the error"
else
  echo "FAIL: a program that does not exist: the copy writes the error"
  failed=1
fi
sleep 1
expect_no_handler "a program that does not exist: the copies of kwm exit without the exit handlers"
expect_no_copy "a program that does not exist: no copy of kwm stays"

if [ "$failed" -ne 0 ]; then
  echo "kwm-test-spawn: the log of kwm:" >&2
  tail -80 "$work/river.log" >&2
  exit 1
fi
echo "kwm-test-spawn: all tests passed"
