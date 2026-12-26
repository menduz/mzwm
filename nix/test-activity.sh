# Tests the activity of the windows of kwm (FEATURES.md AC): the idle
# inhibitor and the locks of the Inhibit portal make a window busy (AC6),
# its end without the focus gives activity (AC7), the focus ends it, a
# request to activate a window with a foreign token is attention (AC4), and
# a click on a notification gives the client a token of kwm before
# ActionInvoked (AC2), with which the client presents its window (AC3); the
# token is spent then. Run it with the environment of `kwm-test-activity`
# in tests.nix, with a river that has river_window_activity_v1 (the river
# fork):
#
#   nix/build-once.sh checks.x86_64-linux.activity --override-input river git+file://$PWD/../river
#
# test-client.py gives the windows (their control FIFO: inhibit, uninhibit,
# activate, activate-self, export), and test-notify.py the notification and
# the calls of InhibitStart and InhibitEnd.
#
# Usage: kwm-test-activity
set -euo pipefail

TEST_NAME=activity

# config.def.zon with a binding that maximizes, as the other tests.
TEST_KWM_CONFIG=$(python3 - "$TEST_DEFAULT_CONFIG" <<'PY'
import sys
text = open(sys.argv[1]).read()
line = '            .{ .keysym = "m", .modifiers = .{ .mod4 = true }, .event = .{ .click = .{ .pressed = .toggle_maximize } } },\n'
marker = "        .key = .{\n"
assert text.count(marker) == 1
print(text.replace(marker, marker + line), end="")
PY
)

export XDG_DATA_DIRS=$TEST_NOTIFY_THEMES

# shellcheck source=test-lib.sh
source "$TEST_LIB"

if ! python3 "$TEST_SECURITY_CONTEXT" --has-global river_window_activity_v1; then
  echo "skip: river has no river_window_activity_v1"
  exit 0
fi

start_input

mkfifo "$work/notify"
: >"$work/results"
python3 "$TEST_NOTIFY" "$work/notify" "$work/results" &
pids+=("$!")
exec {notify_fd}>"$work/notify"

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

expect_line() {
  for _ in $(seq 50); do
    if grep -qE "$1" "$work/results"; then
      echo "ok: $2"
      return
    fi
    sleep 0.1
  done
  echo "FAIL: $2 (no line /$1/)"
  failed=1
}

send() {
  local before
  before=$(grep -c '^done$' "$work/results" || true)
  echo "$*" >&"$notify_fd"
  for _ in $(seq 100); do
    [ "$(grep -c '^done$' "$work/results" || true)" -gt "$before" ] && return
    sleep 0.1
  done
  echo "kwm-test-$TEST_NAME: test-notify.py did not do: $*" >&2
  exit 1
}

# ctl <name> <command>: a command to the window <name> (test-client.py).
ctl() {
  for _ in $(seq 50); do
    [ -p "$work/$1.state.ctl" ] && break
    sleep 0.1
  done
  echo "${*:2}" >"$work/$1.state.ctl"
}

# ptr <name>: the window of kwm with the app id <name>, as the log names it.
ptr() {
  grep -E "<window@[^>]+> app_id: $1\$" "$work/river.log" | tail -1 | sed -E 's/.*<(window@[^>]+)>.*/\1/'
}

chord() {
  local code
  for code in "$@"; do input "key $code down"; done
  for ((i = $#; i >= 1; i--)); do input "key ${!i} up"; done
}
SUPER=125
ALT=56
LEFT=105

# Two windows of the host share a host window (HW1): w2 is the active tab,
# w1 a hidden tab.
open w1 --decoration
expect_state w1 "activated=1" "w1 shows with the focus"
open w2 --decoration
expect_state w2 "activated=1" "w2 joins the host window as the active tab"
expect_state w1 "activated=0" "w1 is a hidden tab"
w1=$(ptr w1)
w2=$(ptr w2)

# AC6, AC7: an idle inhibitor makes w1 busy; its end, without the focus,
# gives w1 activity.
ctl w1 inhibit
expect_log "<$w1> busy: true, activity: false \(idle\)" "an idle inhibitor makes w1 busy (AC6)"
ctl w1 uninhibit
expect_log "<$w1> busy: false, activity: true \(idle\)" "the end of the inhibitor without the focus gives w1 activity (AC7)"

# The focus ends the activity (AC7): tab_focus shows w1 with the focus.
chord $SUPER $ALT $LEFT
expect_state w1 "activated=1" "tab_focus focuses w1"
expect_log "<$w1> busy: false, activity: false \(focus\)" "the focus ends the activity of w1 (AC7)"

# AC4: a request to activate w2 with a token of its own (not of kwm) does
# not move the focus: w2 wants attention.
ctl w2 activate-self
expect_log "<$w2> activation requested \(token of kwm: false\): attention" "a foreign token asks for attention (AC4)"
expect_log "<$w2> busy: false, activity: true \(attention\)" "w2 has activity (AC7)"
expect_state w1 "activated=1" "w1 keeps the focus"

# AC6: a lock of the Inhibit portal names w2 by its exported handle.
ctl w2 export
for _ in $(seq 50); do
  [ -s "$work/w2.state.handle" ] && break
  sleep 0.1
done
handle=$(cat "$work/w2.state.handle")
send inhibit-start /lock/1 "wayland:$handle"
expect_log "<$w2> busy: true, activity: true \(lock_start\)" "a lock of the Inhibit portal with the handle of w2 makes w2 busy (AC6)"
send inhibit-start /lock/2 "wayland:unknown"
send inhibit-end /lock/1
expect_log "<$w2> busy: false, activity: true \(lock_end\)" "InhibitEnd ends it"
if grep -qE "lock /lock/2: window window@" "$work/river.log"; then
  echo "FAIL: a lock with an unknown handle named a window"
  failed=1
else
  echo "ok: a lock with an unknown handle names no window"
fi

# A lock of the process of w1 (a request without a window: the backend
# gives the pid of the caller) names the windows of that process.
send inhibit-start /lock/3 "pid:${client[w1]}"
expect_log "<$w1> busy: true, activity: false \(lock_start\)" "a lock with the pid of the client of w1 makes w1 busy (AC6)"
send inhibit-end /lock/3
expect_log "<$w1> busy: false, activity: false \(lock_end\)" "w1 has the focus: the end of the lock gives no activity (AC7)"

# AC2, AC3: a click on a notification with a default action gives the
# client a token of kwm, then ActionInvoked; the client activates w2 with
# it, and kwm presents w2: the tab shows with the focus, and the activity
# ends.
send notify click Click actions=default,Open
sleep 0.6
input move 1000 50
input press
input release
input move 400 400
expect_line "^token $(sed -n 's/^id click //p' "$work/results") " "ActivationToken comes (AC2)"
expect_line "^action $(sed -n 's/^id click //p' "$work/results") default$" "then ActionInvoked"
if [ "$(grep -nE '^(token|action) ' "$work/results" | head -1 | cut -d' ' -f1 | sed 's/.*://')" = "token" ]; then
  echo "ok: the token comes before the action"
else
  echo "FAIL: the token comes before the action"
  failed=1
fi
token=$(sed -nE 's/^token [0-9]+ //p' "$work/results" | tail -1)
ctl w2 activate "$token"
expect_log "<$w2> activation requested \(token of kwm: true\): present" "the token of kwm presents w2 (AC3)"
expect_state w2 "activated=1" "w2 shows with the focus"
expect_log "<$w2> busy: false, activity: false \(focus\)" "the focus ends the activity of w2"

# The token is spent: river forgets a token at its first use, thus a second
# request with it reaches no one, and w2 keeps the focus.
ctl w1 activate "$token"
sleep 1
if grep -qE "<$w1> activation requested" "$work/river.log"; then
  echo "FAIL: a spent token reached kwm"
  failed=1
else
  echo "ok: a spent token does not activate a window"
fi
expect_state w2 "activated=1" "w2 keeps the focus"

# AC5, AC10: a notification of the process of w1 (its desktop entry is its
# app ID) without an action: w1 gets activity (AC7); a click on it
# presents w1.
send notify plain Plain desktop=w1
expect_log "<$w1> busy: false, activity: true \(notification\)" "a notification of w1 gives w1 activity (AC5, AC7)"
sleep 0.6
input move 1000 50
input press
input release
input move 400 400
expect_log "notification [0-9]+: present <?$w1>?" "a click on the notification without an action presents w1 (AC10)"
expect_state w1 "activated=1" "w1 shows with the focus"
expect_log "<$w1> busy: false, activity: false \(focus\)" "and its activity ends"

if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/river.log" "$TEST_SCREENSHOT_DIR/river.log"
fi
if [ "$failed" -ne 0 ]; then
  echo "kwm-test-$TEST_NAME: FAILED" >&2
  grep -E "activity|activation|lock|busy|token|notification" "$work/river.log" | tail -60 >&2
  exit 1
fi
echo "kwm-test-$TEST_NAME: passed"
