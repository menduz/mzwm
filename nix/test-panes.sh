# Tests the panes of a host window of kwm (FEATURES.md HW14 to HW20): a tab
# dropped near an edge of the client of a pane splits the pane, the band
# between the panes resizes them, the pointer on the pane without the focus
# focuses it, a tab dropped near the center of a pane joins its tabs, a
# pane goes with its last tab, Alt+Tab goes through the panes then to the
# next window (HW25), Super+]/Super+[ go around the tabs of the focused pane
# (HW6, HW17), and Super+Tab goes to the next tag with a window (TG4). Refer to
# src/lib/tabs/split_tree.zig and src/wm/host.zig. Run it with the
# environment of `kwm-test-panes` in tests.nix, with a river that has
# river_window_security_context_v1 (as test-tabs.sh):
#
#   nix build path:.#checks.x86_64-linux.panes --override-input river git+file://$PWD/../river
#
# Usage: kwm-test-panes
#
# With TEST_SCREENSHOT_DIR, the test writes panes.png (two panes side by
# side) there, and the log of kwm (river.log).
set -euo pipefail

TEST_NAME=panes

hooks=$(mktemp -d)
mkdir -p "$hooks/proc"
cat >"$hooks/sandboxes.json" <<'JSON'
{"host": {"color": "#808080"}, "environments": {"work": {"color": "#008080"}}}
JSON
export KWM_TEST_SANDBOX_PROC=$hooks/proc
export KWM_TEST_SANDBOX_CONFIG=$hooks/sandboxes.json

# config.def.zon with a binding that maximizes.
TEST_KWM_CONFIG=$(python3 - "$TEST_DEFAULT_CONFIG" <<'PY'
import sys
text = open(sys.argv[1]).read()
line = '            .{ .keysym = "m", .modifiers = .{ .mod4 = true }, .event = .{ .click = .{ .pressed = .toggle_maximize } } },\n'
marker = "        .key = .{\n"
assert text.count(marker) == 1
print(text.replace(marker, marker + line), end="")
PY
)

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

log_count() {
  grep -cE "$1" "$work/river.log" || true
}

# log_lines: the number of lines of the log of kwm now.
log_lines() {
  wc -l <"$work/river.log"
}

# log_since <line>: the report of a FAIL: the lines of the log of kwm after
# the line <line> about the host windows, the panes, the title bars and the
# maximized state, on stderr.
log_since() {
  tail -n +"$(( $1 + 1 ))" "$work/river.log" \
    | grep -E "maximize|row of pane|tabs of pane|floating|focus|pane [0-9]+|tab [0-9]+|title bar|deinit|rendering to|pointer enter|manage start|render start|managed|host" \
    | grep -vE "append key binding|solid_color_component|render\.component" >&2
}

# The rows of the panes of the host window of the sandbox: title_bar.zig
# logs "row of pane N (<app id of the active tab>)" for each row it draws,
# and the tabs of the sandbox are w1 to w4. The window of the host (plain)
# is in a host window of its own too (HW7), and its title bar is a row
# "(plain)" that comes and goes with the layout: alone in the layout it
# fills the output and has none (HW12). The counts below take only the rows
# of the sandbox.
sandbox_row='row of pane [0-9]+ \(w[0-9]+\)'

expect_log_count() {
  for _ in $(seq 50); do
    if [ "$(log_count "$1")" -ge "$2" ]; then
      echo "ok: $3"
      return
    fi
    sleep 0.1
  done
  echo "FAIL: $3 ($(log_count "$1") of $2 lines '$1' in the log)"
  failed=1
}

# pane_place <app id>: "x y w h" of the pane that shows the window with
# that app id, from the last "pane N (app) at (x, y) wxh" line of the log;
# in the exclusive area of the output.
pane_place() {
  grep -E "pane [0-9]+ \($1\) at \(-?[0-9]+, -?[0-9]+\) [0-9]+x[0-9]+" "$work/river.log" | tail -1 \
    | sed -E 's/.* at \((-?[0-9]+), (-?[0-9]+)\) ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/'
}

# band_place: "x y w h" of the last band of the log.
band_place() {
  grep -E "band of split [0-9]+ \([a-z]+\) at" "$work/river.log" | tail -1 \
    | sed -E 's/.* at \((-?[0-9]+), (-?[0-9]+)\) ([0-9]+)x([0-9]+).*/\1 \2 \3 \4/'
}

# tab_place <app id>: "x0 x1" of the tab of the window in its tab bar.
tab_place() {
  grep -E "tab [0-9]+ \($1\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-([0-9]+).*/\1 \2/'
}

# window_place <app id>: "x y" of the place where the window renders.
window_place() {
  local ptr
  ptr=$(grep -E "<window@[^>]+> app_id: $1\$" "$work/river.log" | tail -1 | sed -E 's/.*(<window@[^>]+>).*/\1/')
  [ -n "$ptr" ] || { echo "kwm-test-$TEST_NAME: no window with the app id $1 in the log" >&2; exit 1; }
  grep -F "$ptr rendering to" "$work/river.log" | tail -1 | sed -E 's/.*\(x: (-?[0-9]+), y: (-?[0-9]+)\).*/\1 \2/'
}

chord() {
  local code
  for code in "$@"; do input "key $code down"; done
  for ((i = $#; i >= 1; i--)); do input "key ${!i} up"; done
}
SUPER=125
SHIFT=42
ALT=56
DOWN=108
M=50
KEY_1=2
KEY_2=3
KEY_3=4
TAB=15
BRACKETLEFT=26
BRACKETRIGHT=27
bar_height=23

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
host_height=$(field w2 height)
start_input

# A drag of the tab of w2 out of the tab bar, and a drop near the right
# edge of the client of w1 (the pane of the host window, HW18): w2 gets a
# new pane at the right, w1 keeps the left.
read -r win_x win_y <<<"$(window_place w2)"
read -r t0 t1 <<<"$(tab_place w2)"
echo "press on the tab of w2 at $((win_x + (t0 + t1) / 2)), $((bar_height + win_y + 12))"
input "move $((win_x + (t0 + t1) / 2)) $((bar_height + win_y + 12))"
input "press"
input "move $((win_x + (t0 + t1) / 2 + 10)) $((bar_height + win_y + 120))"
expect_state w2 "tiled=0" "the tab floats out of the tab bar"
# The other tab shows in the host window, without the focus: the pointer
# holds w2.
sleep 0.5
read -r p1x p1y <<<"$(window_place w1)"
input "move $((p1x + host_width * 9 / 10)) $((bar_height + p1y + host_height / 2))"
sleep 0.3
input "release"
expect_log "splits: pane [0-9]+ at the right with 1 tabs, 2 panes" "the drop at the right edge of the pane splits it"
expect_state w2 "tiled=1.*activated=1|activated=1.*tiled=1" "the dropped window is the active tab of the new pane, tiled, with the focus"
expect_log "pane [0-9]+ \(w1\) at" "w1 has a pane"
expect_log "pane [0-9]+ \(w2\) at" "w2 has a pane"
for _ in $(seq 50); do
  [ "$(field w1 width)" != "$host_width" ] && [ "$(field w2 width)" != "$host_width" ] && break
  sleep 0.1
done
read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
read -r b_x b_y b_w b_h <<<"$(pane_place w2)"
echo "the panes: w1 at $a_x, $a_y ${a_w}x$a_h; w2 at $b_x, $b_y ${b_w}x$b_h (the host window ${host_width}x$host_height)"
if [ "$((a_w + 4 + b_w))" = "$host_width" ] && [ "$b_x" = "$((a_x + a_w + 4))" ] && [ "$a_y" = "$b_y" ]; then
  echo "ok: the panes divide the width of the host window with a band of 4 between them"
else
  echo "FAIL: the panes divide the width of the host window with a band of 4 (w1 ${a_w}, w2 ${b_w}, host ${host_width})"
  failed=1
fi
if [ "$(field w1 width)" = "$a_w" ] && [ "$(field w2 width)" = "$b_w" ]; then
  echo "ok: each window has the width of its pane"
else
  echo "FAIL: each window has the width of its pane (w1 $(field w1 width) for $a_w, w2 $(field w2 width) for $b_w)"
  failed=1
fi
expect_log "band of split [0-9]+ \(horizontal\) at \($((a_x + a_w)), $a_y\) 4x$a_h" "the band is between the panes, as tall as them"
sleep 1
grim "$work/panes.png"
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/panes.png" "$TEST_SCREENSHOT_DIR/"
fi

# The pointer on the pane without the focus (HW17): the client and the row of
# the active tab of every pane take the pointer, and the focus follows the
# pointer (sloppy_focus of config.def.zon) onto the client of w1, back onto
# the client of w2, and a click on the tab of w1 in its row focuses w1. Until
# 2026-12-25 the frame of the host window (the raised border around the whole
# place, a decoration of the window in the layout, HW15) took the pointer over
# the other panes: w1 got no motion and no press.
read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
read -r b_x b_y b_w b_h <<<"$(pane_place w2)"
input "move $((a_x + a_w / 2)) $((bar_height + a_y + a_h / 2))"
expect_state w1 "activated=1" "the pointer on the client of the pane of w1 focuses w1"
expect_state w2 "activated=0" "w2 loses the focus to the pane of w1"
input "move $((b_x + b_w / 2)) $((bar_height + b_y + b_h / 2))"
expect_state w2 "activated=1" "the pointer on the client of the pane of w2 focuses w2 again"
expect_state w1 "activated=0" "w1 loses the focus to the pane of w2"
read -r t0 t1 <<<"$(tab_place w1)"
input "move $((a_x + (t0 + t1) / 2)) $((bar_height + a_y + 12))"
input "press"
input "release"
expect_state w1 "activated=1" "a click on the tab of w1 in its row focuses w1"
expect_state w2 "activated=0" "w2 loses the focus to the click on the row of w1"
# A click on the client of w2 gives the focus back to its pane: the steps
# below add a window to the focused pane, the one of w2.
input "move $((b_x + b_w / 2)) $((bar_height + b_y + b_h / 2))"
input "press"
input "release"
expect_state w2 "activated=1" "a click on the client of w2 focuses its pane again"
expect_state w1 "activated=0" "w1 shows in its pane without the focus"

# A drag of the band to the left by 60 px: the left pane is 60 narrower,
# the right one wider (HW15).
read -r band_x band_y band_w band_h <<<"$(band_place)"
input "move $((band_x + 2)) $((bar_height + band_y + band_h / 2))"
input "press"
input "move $((band_x + 2 - 30)) $((bar_height + band_y + band_h / 2))"
input "move $((band_x + 2 - 60)) $((bar_height + band_y + band_h / 2))"
input "release"
for _ in $(seq 50); do
  [ "$(field w1 width)" = "$((a_w - 60))" ] && break
  sleep 0.1
done
if [ "$(field w1 width)" = "$((a_w - 60))" ] && [ "$(field w2 width)" = "$((b_w + 60))" ]; then
  echo "ok: the drag of the band moved 60 px from the left pane to the right one"
else
  echo "FAIL: the drag of the band moved 60 px (w1 $(field w1 width) for $((a_w - 60)), w2 $(field w2 width) for $((b_w + 60)))"
  failed=1
fi

# A new window joins the focused pane (the one of w2) as a tab; its tab
# dragged out and dropped near the center of the pane of w1 joins the tabs
# of that pane (HW18).
in_sandbox w3
expect_state w3 "activated=1" "a new window joins the focused pane as the active tab"
expect_state w2 "activated=0" "w2 is a hidden tab of its pane"
expect_log "pane [0-9]+ \(w3\) at" "w3 shows in the pane of w2"
read -r w3_x w3_y <<<"$(window_place w3)"
read -r t0 t1 <<<"$(tab_place w3)"
input "move $((w3_x + (t0 + t1) / 2)) $((bar_height + w3_y + 12))"
input "press"
input "move $((w3_x + (t0 + t1) / 2 - 10)) $((bar_height + w3_y + 120))"
expect_state w3 "tiled=0" "the tab of w3 floats out of its row"
sleep 0.5
read -r a_x a_y a_w a_h <<<"$(pane_place w1)"
input "move $((a_x + a_w / 2)) $((bar_height + a_y + a_h / 2))"
sleep 0.3
input "release"
expect_log "drop .*: the tabs of pane" "the drop at the center of the pane of w1 joins its tabs"
expect_state w3 "tiled=1.*activated=1|activated=1.*tiled=1" "w3 is the active tab of the pane of w1, with the focus"
expect_state w1 "activated=0" "w1 is a hidden tab of its pane now"
if [ "$(field w3 width)" = "$(field w1 width)" ]; then
  echo "ok: w3 has the width of the pane of w1"
else
  echo "FAIL: w3 has the width of the pane of w1 ($(field w3 width), $(field w1 width))"
  failed=1
fi

# The last tab of a pane goes: the pane goes, and the sibling takes the
# place (HW19). w2 is alone in the right pane.
close w2
expect_log "pane [0-9]+ goes, 1 panes" "the pane of w2 goes with its last tab"
for _ in $(seq 50); do
  [ "$(field w3 width)" = "$host_width" ] && break
  sleep 0.1
done
if [ "$(field w3 width)" = "$host_width" ]; then
  echo "ok: the pane of w3 and w1 has the whole place of the host window again"
else
  echo "FAIL: the pane of w3 and w1 has the whole place ($(field w3 width) for $host_width)"
  failed=1
fi

# A maximized host window with panes (HW20): a new window joins the pane,
# its tab dragged out and dropped at the left edge of the pane makes a
# pane at the left; then the host window maximized with Super+M is so with
# both panes: they divide the usable area of the output, and the bar shows
# the rows of the two panes of the top row in its title area.
in_sandbox w4
expect_state w4 "activated=1" "a new window joins the pane as the active tab"
read -r w4_x w4_y <<<"$(window_place w4)"
read -r t0 t1 <<<"$(tab_place w4)"
input "move $((w4_x + (t0 + t1) / 2)) $((bar_height + w4_y + 12))"
input "press"
input "move $((w4_x + (t0 + t1) / 2 + 10)) $((bar_height + w4_y + 120))"
expect_state w4 "tiled=0" "the tab of w4 floats out of its row"
sleep 0.5
read -r a_x a_y a_w a_h <<<"$(pane_place w3)"
input "move $((a_x + a_w / 10)) $((bar_height + a_y + a_h / 2))"
sleep 0.3
input "release"
expect_log "splits: pane [0-9]+ at the left with 1 tabs, 2 panes" "the drop at the left edge of the pane splits it"
expect_state w4 "tiled=1.*activated=1|activated=1.*tiled=1" "w4 is the active tab of the new pane at the left, with the focus"
sleep 0.5
bar_tabs=$(log_count "tabs of pane .* in the bar")
chord $SUPER $M
expect_state w4 "maximized=1" "the host window is maximized"
expect_log_count "tabs of pane .* in the bar" $((bar_tabs + 2)) "the bar shows the rows of the two panes of the maximized host window (HW20)"
sleep 1
read -r a_x a_y a_w a_h <<<"$(pane_place w4)"
read -r b_x b_y b_w b_h <<<"$(pane_place w3)"
if [ "$a_x" -lt "$b_x" ] && [ "$((a_w + 4 + b_w))" -gt "$host_width" ]; then
  echo "ok: the panes divide the usable area of the output of the maximized host window (w4 ${a_w}, w3 ${b_w})"
else
  echo "FAIL: the panes divide the usable area of the output (w4 at $a_x ${a_w}, w3 at $b_x ${b_w}, the tiled host window was $host_width)"
  failed=1
fi
# The rows in the bar line up with the panes (HW20): the row of the left
# pane ends where the pane ends, and the row of the right pane starts where
# the pane starts, the band of the panes between them. bar.draw_tabs logs
# the span of each row in the dynamic component of the bar and the width
# of the tags before it (the scale is 1). Until 2026-12-26 the rows shared
# the title area in the proportion of the widths of the panes: the title
# area starts after the tags, so the rows did not line up.
pane_id() {
  grep -E "pane [0-9]+ \($1\) at" "$work/river.log" | tail -1 | sed -E "s/.*pane ([0-9]+) \($1\) at.*/\1/"
}
bar_span() {
  grep -E "tabs of pane $1 of .* in the bar, -?[0-9]+ to -?[0-9]+, after [0-9]+ of the tags" "$work/river.log" | tail -1 \
    | sed -E 's/.*in the bar, (-?[0-9]+) to (-?[0-9]+), after ([0-9]+) of the tags.*/\1 \2 \3/'
}
read -r l0 l1 tags_w <<<"$(bar_span "$(pane_id w4)")"
read -r r0 r1 _ <<<"$(bar_span "$(pane_id w3)")"
echo "the rows in the bar: w4 $((l0 + tags_w))-$((l1 + tags_w)), w3 $((r0 + tags_w))-$((r1 + tags_w)); the panes: w4 $a_x-$((a_x + a_w)), w3 $b_x-$((b_x + b_w))"
if [ "$((l1 + tags_w))" = "$((a_x + a_w))" ] && [ "$((r0 + tags_w))" = "$b_x" ]; then
  echo "ok: the rows in the bar line up with the panes of the maximized host window (HW20)"
else
  echo "FAIL: the rows in the bar line up with the panes of the maximized host window (HW20)"
  failed=1
fi
# The pointer on the other pane focuses it (HW17), and the host window
# stays maximized (HW20): the panes keep their places. Until 2026-12-26 the
# maximized state stayed with the window of the pane that lost the focus,
# and the host window alternated between the maximized place and the place
# of a window that fills the output.
max_w4=$(field w4 width)x$(field w4 height)
max_w3=$(field w3 width)x$(field w3 height)
input "move $((b_x + b_w / 2)) $((bar_height + b_y + b_h / 2))"
expect_state w3 "activated=1" "the pointer on the pane of w3 focuses w3 in the maximized host window (HW17)"
input "move $((a_x + a_w / 2)) $((bar_height + a_y + a_h / 2))"
expect_state w4 "activated=1" "the pointer on the pane of w4 focuses w4 again"
input "move $((b_x + b_w / 2)) $((bar_height + b_y + b_h / 2))"
expect_state w3 "activated=1" "the pointer on the pane of w3 focuses w3 again"
sleep 0.5
if [ "$(field w4 width)x$(field w4 height)" = "$max_w4" ] && [ "$(field w3 width)x$(field w3 height)" = "$max_w3" ]; then
  echo "ok: the host window stays maximized through the focus of its panes (HW20)"
else
  echo "FAIL: the host window stays maximized through the focus of its panes (w4 $(field w4 width)x$(field w4 height) for $max_w4, w3 $(field w3 width)x$(field w3 height) for $max_w3)"
  failed=1
fi
input "move $((a_x + a_w / 2)) $((bar_height + a_y + a_h / 2))"
expect_state w4 "activated=1" "the pointer gives the focus back to w4"
chord $SUPER $M
expect_state w4 "maximized=0" "the host window is tiled again"
# The rows come back into the title bar of the host window: the counts
# below start after that render.
sleep 1

# A change of the tags of a tab of a host window with panes (HW23): the
# three tabs of the two panes go to the tag 2 together, the panes stay, and
# the active tab keeps the focus there; then back on the tag 1.
#
# Alone on the tag 2, the host window fills the output: the bar shows the
# rows of its two panes, and no pane draws a row of its own (HW12, HW20);
# back on the tag 1, beside the window of the host, the rows are in the
# title bar of the host window again. Until 2026-12-26 the panes drew their
# rows also: Window.has_title_bar gave split_tree.pane_has_row only the
# maximized state, not "fills the output", and the pane without the focus
# read "fills the output" from its own geometry, which stays the place of
# the host window of before the change of tags (the row twice, in the bar
# and in the window).
panes_gone=$(log_count "pane [0-9]+ goes")
rows=$(log_count "$sandbox_row")
rows_line=$(log_lines)
bar_tabs=$(log_count "tabs of pane .* in the bar")
chord $SUPER $SHIFT $KEY_2
expect_log_count "set tag: 10$" 3 "the three tabs of the two panes take the tag 2"
chord $SUPER $KEY_2
expect_state w4 "activated=1" "the active tab shows on the tag 2 with the focus"
if [ "$(log_count "pane [0-9]+ goes")" -eq "$panes_gone" ]; then
  echo "ok: the panes stay through the change of tags"
else
  echo "FAIL: a pane went on the change of tags"
  failed=1
fi
expect_log_count "tabs of pane .* in the bar" $((bar_tabs + 2)) "alone on the tag 2, the host window fills the output: the bar shows the rows of its two panes (HW12, HW20)"
sleep 0.5
if [ "$(log_count "$sandbox_row")" -eq "$rows" ]; then
  echo "ok: no pane of the host window that fills the output draws a row of its own (HW20)"
else
  echo "FAIL: a pane of the host window that fills the output drew a row of its own ($(($(log_count "$sandbox_row") - rows)) rows; HW20)"
  failed=1
  log_since "$rows_line"
fi
chord $SUPER $SHIFT $KEY_1
chord $SUPER $KEY_1
expect_state w4 "activated=1" "the host window is back on the tag 1 with its active tab"
expect_log_count "$sandbox_row" $((rows + 2)) "back on the tag 1, beside the window of the host, the two panes draw their rows in the title bar again (HW16)"

# The maximize of a tab of a floating host window with panes (HW20, WS8):
# a press on the tag of the sandbox (in the row of w4, the first pane) and
# a drag far enough float the host window with its three tabs (HW21); then
# Super+M tiles the host window with all its tabs, which keep it, and
# maximizes it with both panes: the bar shows the rows of the two panes,
# and no pane draws a row of its own. Until 2026-12-26 the maximized tab
# left the host window for one of its own (as toggle_floating, HW11): the
# bar showed its tab, and the other tabs stayed floating above it with
# their rows (the rows in the bar and in the window). Super+M again: the
# host window stays tiled (WS8), beside the window of the host, with the
# rows in its title bar.
#
# The count takes the rows of the sandbox only ($sandbox_row): while the
# host window floats, the window of the host is alone in the layout, fills
# the output and has no title bar; the maximize tiles the host window
# beside it, and the window of the host draws the row of its own host
# window again. That row is not a row of a pane of the maximized host
# window.
read -r a_x a_y a_w a_h <<<"$(pane_place w4)"
read -r t0 t1 <<<"$(tab_place w4)"
tag_x=$((a_x + t0 / 2))
tag_y=$((bar_height + a_y + 12))
echo "press on the tag of the row of w4 at $tag_x, $tag_y (the first tab at $t0)"
input "move $tag_x $tag_y"
input "press"
input "move $((tag_x + 20)) $((tag_y + 100))"
expect_state w4 "tiled=0" "the host window floats when the pointer moves its tag far enough (HW21)"
input "move $((tag_x + 60)) $((tag_y + 60))"
input "release"
expect_log "floating: true with 3 tabs" "the host window floats with its three tabs (HW21)"
expect_state w3 "tiled=0" "the other pane floats with it"
expect_state w4 "activated=1" "the press on the tag focused w4, the active tab of the first pane"
sleep 1
rows=$(log_count "$sandbox_row")
rows_line=$(log_lines)
bar_tabs=$(log_count "tabs of pane .* in the bar")
leaves=$(log_count "leaves, ")
chord $SUPER $M
expect_state w4 "maximized=1" "the tab is maximized"
expect_log "floating: false with 3 tabs" "the host window is tiled with its three tabs for the maximize (HW20)"
expect_state w4 "tiled=1" "the maximized tab is tiled"
expect_state w3 "tiled=1" "the other pane is tiled with it"
if [ "$(log_count "leaves, ")" -eq "$leaves" ]; then
  echo "ok: no tab leaves the host window on the maximize"
else
  echo "FAIL: a tab left the host window on the maximize"
  failed=1
fi
expect_log_count "tabs of pane .* in the bar" $((bar_tabs + 2)) "the bar shows the rows of the two panes of the maximized host window (HW20)"
sleep 0.5
if [ "$(log_count "$sandbox_row")" -eq "$rows" ]; then
  echo "ok: no pane of the maximized host window draws a row of its own (HW20)"
else
  echo "FAIL: a pane of the maximized host window drew a row of its own ($(($(log_count "$sandbox_row") - rows)) rows; HW20)"
  failed=1
  log_since "$rows_line"
fi
chord $SUPER $M
expect_state w4 "maximized=0" "the host window is not maximized"
expect_state w4 "tiled=1" "the host window stays tiled after the maximize (WS8)"
expect_log_count "$sandbox_row" $((rows + 2)) "beside the window of the host, the two panes draw their rows in the title bar again (HW16)"

# Alt+Tab and Alt+Shift+Tab (focus_iter with panes, HW25): the panes of the
# host window first, then the window of the host, then into the host window
# again at its first pane forward and at its last pane backward. The host
# window has the panes [w4] and [w1, w3] (w3 the active tab), beside the
# window of the host (plain): three steps make the cycle, in each order of
# the two windows in the layout.
expect_state w4 "activated=1" "w4, the first pane, has the focus before Alt+Tab"
chord $ALT $TAB
expect_state w3 "activated=1" "Alt+Tab goes from the first pane to the second pane (HW25)"
expect_state w4 "activated=0" "the first pane loses the focus"
chord $ALT $TAB
expect_state plain "activated=1" "Alt+Tab goes from the last pane to the next window (HW25)"
expect_state w3 "activated=0" "the last pane loses the focus"
chord $ALT $TAB
expect_state w4 "activated=1" "Alt+Tab goes into the host window at its first pane (HW25)"
chord $ALT $SHIFT $TAB
expect_state plain "activated=1" "Alt+Shift+Tab goes from the first pane to the previous window (HW25)"
chord $ALT $SHIFT $TAB
expect_state w3 "activated=1" "Alt+Shift+Tab goes into the host window at its last pane (HW25)"
expect_state w4 "activated=0" "the first pane stays without the focus"
chord $ALT $SHIFT $TAB
expect_state w4 "activated=1" "Alt+Shift+Tab goes from the last pane to the first pane (HW25)"
# Super+] and Super+[ (tab_focus) go around the tabs of the focused pane only
# (HW6, HW17): the pane of w3 has the tabs w1 and w3.
chord $ALT $TAB
expect_state w3 "activated=1" "Alt+Tab focuses the pane of w1 and w3 again"
chord $SUPER $BRACKETRIGHT
expect_state w1 "activated=1" "Super+] shows and focuses the next tab of the pane, around the end (HW6)"
expect_state w3 "activated=0" "w3 is a hidden tab now"
expect_state w4 "activated=0" "the other pane keeps its tab and stays without the focus"
chord $SUPER $BRACKETLEFT
expect_state w3 "activated=1" "Super+[ shows and focuses the previous tab of the pane (HW6)"
expect_state w1 "activated=0" "w1 is a hidden tab again"
chord $ALT $SHIFT $TAB
expect_state w4 "activated=1" "Alt+Shift+Tab gives the focus back to the first pane"

# tab_detach of the only tab of a pane (HW6, HW19): the pane of w4 goes,
# the sibling takes its place, and w4 gets a host window of its own. The
# crash of 2026-12-25: host.remove read the first pane of the sibling after
# Tree.remove had destroyed the node of the sibling (a use after free).
goes=$(log_count "pane [0-9]+ goes")
joins=$(log_count "joins as tab")
chord $SUPER $ALT $DOWN
expect_log_count "pane [0-9]+ goes, 1 panes" $((goes + 1)) "the pane of w4 goes with its detached tab"
expect_log_count "joins as tab" $((joins + 1)) "w4 gets a host window of its own"
expect_state w4 "tiled=1.*activated=1|activated=1.*tiled=1" "w4 shows in its own host window, with the focus"
if grep -q "panic" "$work/river.log"; then
  echo "FAIL: kwm panicked on the detach of the last tab of a pane"
  failed=1
else
  echo "ok: kwm runs after the detach of the last tab of a pane"
fi

# Super+Tab and Super+Shift+Tab (TG4 with occupied): the window of the host
# goes to the tag 3; the next tag with a window after the tag 1 is the tag
# 3, and the next one after the tag 3 is the tag 1 again (around the end);
# the tag 2 has no window and Super+Tab passes it. The pointer on the
# client of the window of the host focuses it first.
read -r plain_x plain_y <<<"$(window_place plain)"
input "move $((plain_x + 60)) $((bar_height + plain_y + 60))"
expect_state plain "activated=1" "the pointer focuses the window of the host"
chord $SUPER $SHIFT $KEY_3
expect_state plain "activated=0" "the window of the host leaves the tag 1 for the tag 3"
chord $SUPER $TAB
expect_state plain "activated=1" "Super+Tab shows the tag 3, the next tag with a window (TG4)"
chord $SUPER $TAB
expect_state plain "activated=0" "Super+Tab shows the tag 1 again, around the end (TG4)"
chord $SUPER $SHIFT $TAB
expect_state plain "activated=1" "Super+Shift+Tab shows the tag 3, the previous tag with a window (TG4)"

if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/river.log" "$TEST_SCREENSHOT_DIR/river.log"
fi
if [ "$failed" -ne 0 ]; then
  echo "kwm-test-$TEST_NAME: FAILED" >&2
  grep -E "host|pane|band|tab|rendering|drop|split|floating" "$work/river.log" | grep -vE "append key binding" | tail -80 >&2
  exit 1
fi
echo "kwm-test-$TEST_NAME: passed"
