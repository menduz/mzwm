# Tests a floating host window with panes (FEATURES.md HW15, HW16, HW21,
# WS1): the host window floats with its two panes at the size it had in the
# layout, keeps its size and its place through the manage sequences of the
# hovers on its tab bars and of a change of the focused pane, and its title
# bar spans it: the rows of the panes of the top row and the band between
# them add up to its width. Refer to src/wm/host.zig and src/wm/window.zig.
#
# The defects of 2026-12-25: each manage sequence halved the place of a
# floating host window with panes. The active tab of a pane gets the size of
# its pane; its client answered with that size, and the dimensions event
# made it the geometry of the window, which is the place of the host window
# (a floating window takes the size of its client). The next manage sequence
# (a hover of the tab bar) divided the halved place again, until the minimum
# size of the client; the clients, larger than their panes, stuck out of the
# rows of the title bar. And the border of the host window, a transparent
# decoration of its window in the layout around the whole place, took the
# pointer of the other panes and of their rows (no press on the tag of the
# first row, no click on another pane) when that window was above them.
#
# Run it with the environment of `kwm-test-floating-panes` in tests.nix,
# with a river that has river_window_security_context_v1 (as test-panes.sh):
#
#   nix build path:.#checks.x86_64-linux.floating-panes --override-input river git+file://$PWD/../river
#
# Usage: kwm-test-floating-panes
#
# With TEST_SCREENSHOT_DIR, the test writes floating-panes.png (the floating
# host window with two panes) there, and the log of kwm (river.log).
set -euo pipefail

TEST_NAME=floating-panes

hooks=$(mktemp -d)
mkdir -p "$hooks/proc"
cat >"$hooks/sandboxes.json" <<'JSON'
{"host": {"color": "#808080"}, "environments": {"work": {"color": "#008080"}}}
JSON
export KWM_TEST_SANDBOX_PROC=$hooks/proc
export KWM_TEST_SANDBOX_CONFIG=$hooks/sandboxes.json

# shellcheck source=test-lib.sh
source "$TEST_LIB"
trap 'rm -rf "$hooks"; cleanup' EXIT

if ! python3 "$TEST_SECURITY_CONTEXT" --has-global river_window_security_context_v1; then
  echo "skip: river has no river_window_security_context_v1: no sandbox, thus no host window"
  exit 0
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

in_sandbox() {
  TEST_CGROUP_DIR=$hooks/proc TEST_SANDBOX=work WAYLAND_DISPLAY=$work/work.sock open "$@" --decoration
}

field() {
  sed -E "s/.* $2=([^ ]+).*/\1/" "$work/$1.state"
}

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

# pane_place <app id>: "x y w h" of the pane that shows the window with
# that app id, from the last "pane N (app) at (x, y) wxh" line of the log;
# in the exclusive area of the output.
pane_place() {
  grep -E "pane [0-9]+ \($1\) at \(-?[0-9]+, -?[0-9]+\) [0-9]+x[0-9]+" "$work/river.log" | tail -1 \
    | sed -E 's/.* at \((-?[0-9]+), (-?[0-9]+)\) ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/'
}

# tab_place <app id>: "x0 x1" of the tab of the window in its tab bar.
tab_place() {
  grep -E "tab [0-9]+ \($1\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-([0-9]+).*/\1 \2/'
}

# row_width <app id>: the width of the last drawn row of tabs of the pane
# that shows the window with that app id (title_bar.zig).
row_width() {
  grep -E "row of pane [0-9]+ \($1\): [0-9]+ px wide" "$work/river.log" | tail -1 | sed -E 's/.*: ([0-9]+) px wide.*/\1/'
}

# window_place <app id>: "x y" of the place where the window renders.
window_place() {
  local ptr
  ptr=$(grep -E "<window@[^>]+> app_id: $1\$" "$work/river.log" | tail -1 | sed -E 's/.*(<window@[^>]+>).*/\1/')
  [ -n "$ptr" ] || { echo "kwm-test-$TEST_NAME: no window with the app id $1 in the log" >&2; exit 1; }
  grep -F "$ptr rendering to" "$work/river.log" | tail -1 | sed -E 's/.*\(x: (-?[0-9]+), y: (-?[0-9]+)\).*/\1 \2/'
}

# sizes: one line with the sizes of the two clients and the places of the
# two panes, for a comparison before and after the hovers.
sizes() {
  echo "w1 $(field w1 width)x$(field w1 height) at $(pane_place w1); w2 $(field w2 width)x$(field w2 height) at $(pane_place w2)"
}

# pane_lines: the count of the pane lines of the log; a wait for a larger
# count reads the places of a new layout of the panes, not the old lines.
pane_lines() {
  grep -cE "pane [0-9]+ \((w1|w2)\) at" "$work/river.log" || true
}

# wait_pane_lines <count>: wait for more pane lines than <count>.
wait_pane_lines() {
  for _ in $(seq 50); do
    [ "$(pane_lines)" -gt "$1" ] && return
    sleep 0.1
  done
  echo "FAIL: no new layout of the panes in the log"
  failed=1
}
bar_height=23
band=4

# A tiled window on the host first: alone on the tag, a host window fills
# the output and has no title bar (its tabs are in the bar, HW12); with it,
# the host window of the sandbox shares the output and has a tab bar.
open plain --decoration
expect_state plain "width=.*activated=1|activated=1.*width=" "a tiled window on the host, with the focus"
in_sandbox w1
expect_state w1 "width=.*activated=1|activated=1.*width=" "the first window of the sandbox shows"
in_sandbox w2
expect_state w2 "activated=1" "the second window joins the host window as the active tab"
expect_state w1 "activated=0" "the first tab is hidden"
host_width=$(field w2 width)
start_input

# A drag of the tab of w2 out of the tab bar, and a drop near the right
# edge of the client of w1 (HW18): w2 gets a new pane at the right, w1
# keeps the left. As test-panes.sh.
read -r win_x win_y <<<"$(window_place w2)"
read -r t0 t1 <<<"$(tab_place w2)"
input "move $((win_x + (t0 + t1) / 2)) $((bar_height + win_y + 12))"
input "press"
input "move $((win_x + (t0 + t1) / 2 + 10)) $((bar_height + win_y + 120))"
expect_state w2 "tiled=0" "the tab floats out of the tab bar"
sleep 0.5
read -r p1x p1y <<<"$(window_place w1)"
input "move $((p1x + host_width * 9 / 10)) $((bar_height + p1y + $(field w1 height) / 2))"
sleep 0.3
input "release"
expect_log "splits: pane [0-9]+ at the right with 1 tabs, 2 panes" "the drop at the right edge of the pane splits it"
expect_state w2 "tiled=1.*activated=1|activated=1.*tiled=1" "the dropped window is the active tab of the new pane, tiled, with the focus"
for _ in $(seq 50); do
  [ "$(field w1 width)" != "$host_width" ] && [ "$(field w2 width)" != "$host_width" ] && break
  sleep 0.1
done
read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
read -r b_x b_y b_w b_h <<<"$(pane_place w2)"
tiled_w=$((a_w + band + b_w))
tiled_h=$a_h
echo "the tiled host window: ${tiled_w}x$tiled_h at $a_x, $a_y; the panes w1 ${a_w}x$a_h, w2 ${b_w}x$b_h"
if [ "$tiled_w" = "$host_width" ]; then
  echo "ok: the panes divide the width of the tiled host window"
else
  echo "FAIL: the panes divide the width of the tiled host window (w1 $a_w, w2 $b_w, host $host_width)"
  failed=1
fi

# A press on the tag of the sandbox (in the row of w1, the first pane) and
# a drag far enough move the host window with both panes (HW21): it floats
# at the size it had in the layout, and the rows go above its place. The
# row of a tiled host window is inside its place, at the top. The press
# focuses w1: it is the window of the host window in the layout then.
read -r t0 t1 <<<"$(tab_place w1)"
tag_x=$((a_x + t0 / 2))
tag_y=$((bar_height + a_y + 12))
echo "press on the tag of the row of w1 at $tag_x, $tag_y (the first tab at $t0)"
lines=$(pane_lines)
input "move $tag_x $tag_y"
input "press"
input "move $((tag_x + 20)) $((tag_y + 100))"
expect_state w1 "tiled=0" "the host window floats when the pointer moves its tag far enough"
input "move $((tag_x + 200)) $((tag_y + 30))"
input "release"
expect_state w2 "tiled=0" "the other pane floats with it"
expect_log "floating: true with 2 tabs" "the host window floats with its two tabs (HW21)"
wait_pane_lines "$lines"
sleep 1
read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
read -r b_x b_y b_w b_h <<<"$(pane_place w2)"
place_w=$((a_w + band + b_w))
place_h=$a_h
echo "the floating host window: ${place_w}x$place_h at $a_x, $a_y; the panes w1 ${a_w}x$a_h, w2 ${b_w}x$b_h"
if [ "$place_w" = "$tiled_w" ] && [ "$place_h" = "$tiled_h" ]; then
  echo "ok: the floating host window has the size it had in the layout (HW21)"
else
  echo "FAIL: the floating host window has the size it had in the layout (${place_w}x$place_h for ${tiled_w}x$tiled_h)"
  failed=1
fi
if [ "$(field w1 width)" = "$a_w" ] && [ "$(field w2 width)" = "$b_w" ] && [ "$(field w1 height)" = "$a_h" ] && [ "$(field w2 height)" = "$b_h" ]; then
  echo "ok: each client has the size of its pane"
else
  echo "FAIL: each client has the size of its pane (w1 $(field w1 width)x$(field w1 height) for ${a_w}x$a_h, w2 $(field w2 width)x$(field w2 height) for ${b_w}x$b_h)"
  failed=1
fi
before=$(sizes)
echo "before the hovers: $before"
grim "$work/floating-panes.png"
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/floating-panes.png" "$TEST_SCREENSHOT_DIR/"
fi

# The pointer goes over the tab bar of each pane and over the clients, three
# times: each change of the hover is a manage sequence. The host window
# keeps its place and its size (WS1, HW15).
for round in 1 2 3; do
  read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
  read -r b_x b_y b_w b_h <<<"$(pane_place w2)"
  read -r t0 t1 <<<"$(tab_place w1)"
  read -r u0 u1 <<<"$(tab_place w2)"
  # The tab of w1, the tag of the sandbox at the left of its row, the tab
  # of w2, the client of w1, the client of w2. The row of a pane of the top
  # row of a floating host window is above its pane.
  input "move $((a_x + (t0 + t1) / 2)) $((bar_height + a_y - 12))"
  input "move $((a_x + 8)) $((bar_height + a_y - 12))"
  input "move $((b_x + (u0 + u1) / 2)) $((bar_height + b_y - 12))"
  input "move $((a_x + a_w / 2)) $((bar_height + a_y + a_h / 2))"
  input "move $((b_x + b_w / 2)) $((bar_height + b_y + b_h / 2))"
  sleep 0.3
  echo "after the hovers of round $round: $(sizes)"
done
sleep 1
after=$(sizes)
if [ "$after" = "$before" ]; then
  echo "ok: the floating host window keeps its size and its place through the hovers"
else
  echo "FAIL: the floating host window keeps its size and its place through the hovers"
  echo "  before: $before"
  echo "  after:  $after"
  failed=1
fi

# The title bar spans the host window: the rows of the two panes and the
# band between them add up to its width, each row as wide as its pane
# (HW16).
read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
read -r b_x b_y b_w b_h <<<"$(pane_place w2)"
row1=$(row_width w1)
row2=$(row_width w2)
echo "the rows: w1 $row1 px, w2 $row2 px; the panes ${a_w} and ${b_w}; the host window $place_w"
if [ "$row1" = "$a_w" ] && [ "$row2" = "$b_w" ] && [ "$((row1 + band + row2))" = "$place_w" ]; then
  echo "ok: the rows of the title bar and the band add up to the width of the host window"
else
  echo "FAIL: the rows of the title bar and the band add up to the width of the host window ($row1 + $band + $row2 for $place_w)"
  failed=1
fi

# A click on the client of w2 focuses its pane (HW17): w2 is the window of
# the host window in the layout again, with the place of the host window.
# The border of the host window, a decoration of w1 above w2 here, lets the
# pointer through to the pane.
input "move $((b_x + b_w / 2)) $((bar_height + b_y + b_h / 2))"
input "press"
input "release"
expect_state w2 "activated=1" "the click on the pane of w2 focuses it"
expect_state w1 "activated=0" "w1 loses the focus"
sleep 1
after=$(sizes)
if [ "$after" = "$before" ]; then
  echo "ok: the floating host window keeps its size and its place through the change of the focused pane"
else
  echo "FAIL: the floating host window keeps its size and its place through the change of the focused pane"
  echo "  before: $before"
  echo "  after:  $after"
  failed=1
fi

# A host window is one window in the stacking order (HW17): a floating
# window with its own decorations (in no host window, HW1) covers the
# lower half of the pane of w1 and has the focus, on top; a click on the
# upper half of the pane of w2 raises the host window with both panes, so
# the pointer on the covered part of the pane of w1 reaches w1 (sloppy
# focus). Until 2026-12-26 only the clicked window went up: the pane of
# w1 stayed below the floating window, and the pointer there focused it.
chord() {
  local code
  for code in "$@"; do input "key $code down"; done
  for ((i = $#; i >= 1; i--)); do input "key ${!i} up"; done
}
open csd
expect_state csd "activated=1" "a window with its own decorations gets the focus"
chord 125 42 57
expect_state csd "tiled=0" "it floats (Super+Shift+Space)"
sleep 0.5
read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
read -r b_x b_y b_w b_h <<<"$(pane_place w2)"
read -r c_x c_y <<<"$(window_place csd)"
c_w=$(field csd width)
c_h=$(field csd height)
# Super+drag from the middle of the window: its top left corner goes to
# the middle of the pane of w1.
from_x=$((c_x + c_w / 2))
from_y=$((bar_height + c_y + c_h / 2))
to_x=$((from_x + a_x + a_w / 2 - c_x))
to_y=$((from_y + a_y + a_h / 2 - c_y))
input "move $from_x $from_y"
input "key 125 down"
input "press"
input "move $(((from_x + to_x) / 2)) $(((from_y + to_y) / 2))"
input "move $to_x $to_y"
input "release"
input "key 125 up"
sleep 0.5
read -r c_x c_y <<<"$(window_place csd)"
echo "the floating window at $c_x, $c_y ${c_w}x$c_h; the pane of w1 at $a_x, $a_y ${a_w}x$a_h; the pane of w2 at $b_x, $b_y ${b_w}x$b_h"
over_x=$((a_x + a_w * 3 / 4))
over_y=$((a_y + a_h * 3 / 4))
if [ "$over_x" -gt "$c_x" ] && [ "$over_x" -lt "$((c_x + c_w))" ] && [ "$over_y" -gt "$c_y" ] && [ "$over_y" -lt "$((c_y + c_h))" ]; then
  echo "ok: the floating window covers the lower right of the pane of w1"
else
  echo "FAIL: the floating window covers the lower right of the pane of w1 ($over_x, $over_y)"
  failed=1
fi
input "move $((c_x + c_w / 2)) $((bar_height + c_y + c_h / 2))"
input "press"
input "release"
expect_state csd "activated=1" "a click on the floating window focuses and raises it"
input "move $((b_x + b_w / 2)) $((bar_height + b_y + a_h / 4))"
input "press"
input "release"
expect_state w2 "activated=1" "a click on the upper half of the pane of w2 focuses w2 and raises the host window"
input "move $over_x $((bar_height + over_y))"
expect_state w1 "activated=1" "the pointer on the lower part of the pane of w1 reaches w1: the pane is above the floating window (HW17)"
expect_state csd "activated=0" "the floating window below does not get the focus"

if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/river.log" "$TEST_SCREENSHOT_DIR/river.log"
fi
if [ "$failed" -ne 0 ]; then
  echo "kwm-test-$TEST_NAME: FAILED" >&2
  grep -E "host|pane|band|row of|rendering|dimensions|floating|goes down" "$work/river.log" | grep -vE "append key binding" | tail -80 >&2
  exit 1
fi
echo "kwm-test-$TEST_NAME: passed"
