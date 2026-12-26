# Tests the host windows of kwm: the tiled windows of a sandbox on the same
# tags share one window in the layout, with a tab for each of them in its
# title bar; only the active tab shows. The keyboard, the pointer (a click,
# a drag, a middle click that closes a tab) and the tabs in the bar; a drag
# from the title area of the bar moves a maximized host window with all its
# tabs, out of the maximized state (HW21 of FEATURES.md). The windows of the
# host are host windows too (HW1): they share host windows of their own, with
# the tag "host" (HW7), apart from the sandbox. Refer to src/wm/host.zig,
# tabs.zig, tab_bar.zig and src/lib/window/drag.zig. Run it with the
# environment of `kwm-test-tabs` in tests.nix.
#
# The sandbox of the test: kwm reads the cgroup of a client from
# KWM_TEST_SANDBOX_PROC/<pid>/cgroup (test-client.py writes it, with
# TEST_CGROUP_DIR and TEST_SANDBOX) and the sandboxes from
# KWM_TEST_SANDBOX_CONFIG. The Wayland security context of the sandbox comes
# from test-security-context.py, as in test-sandbox-verify.sh: a river
# without river_window_security_context_v1 gives no sandbox, and the test
# skips. Run it with a river that has the protocol:
#
#   nix build path:.#checks.x86_64-linux.tabs --override-input river git+file://$PWD/../river
#
# Usage: kwm-test-tabs
#
# With TEST_SCREENSHOT_DIR, the test writes tabs.png (two tabs in a title bar)
# and tabs-bar.png (the tabs in the bar of a maximized host window) there,
# and the log of kwm (river.log).
set -euo pipefail

TEST_NAME=tabs

hooks=$(mktemp -d)
mkdir -p "$hooks/proc"
cat >"$hooks/sandboxes.json" <<'JSON'
{"host": {"color": "#808080"}, "environments": {"work": {"color": "#008080"}}}
JSON
export KWM_TEST_SANDBOX_PROC=$hooks/proc
export KWM_TEST_SANDBOX_CONFIG=$hooks/sandboxes.json

# config.def.zon with a binding that maximizes, for the tabs in the bar.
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

# in_sandbox <name> [flags]: a window of the sandbox "work", with server
# side decorations (a client without xdg-decoration draws its own, and a
# window with its own decorations is in no host window).
in_sandbox() {
  TEST_CGROUP_DIR=$hooks/proc TEST_SANDBOX=work WAYLAND_DISPLAY=$work/work.sock open "$@" --decoration
}

# field <name> <field>: a value of the state line of a window.
field() {
  sed -E "s/.* $2=([^ ]+).*/\1/" "$work/$1.state"
}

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

# log_count <regex>: the count of the lines of the log of kwm that match.
log_count() {
  grep -cE "$1" "$work/river.log" || true
}

# expect_log_count <regex> <count> <description>: the log of kwm gets at
# least <count> lines that match.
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

# window_place <app id>: "x y" of the place of the tiled window with that
# app id, in the exclusive area of the output (the last "rendering to" line
# of its log); its title bar is at the top of the place.
window_place() {
  local ptr
  ptr=$(grep -E "<window@[^>]+> app_id: $1\$" "$work/river.log" | tail -1 | sed -E 's/.*(<window@[^>]+>).*/\1/')
  [ -n "$ptr" ] || { echo "kwm-test-$TEST_NAME: no window with the app id $1 in the log" >&2; exit 1; }
  grep -F "$ptr rendering to" "$work/river.log" | tail -1 | sed -E 's/.*\(x: (-?[0-9]+), y: (-?[0-9]+)\).*/\1 \2/'
}

# window_ptr <app id>: the pointer of the window with that app id in the
# log ("<window@...>").
window_ptr() {
  grep -E "<window@[^>]+> app_id: $1\$" "$work/river.log" | tail -1 | sed -E 's/.*(<window@[^>]+>).*/\1/'
}

# chord <evdev codes...>: press the keys in order and release them in the
# opposite order.
chord() {
  local code
  for code in "$@"; do input "key $code down"; done
  for ((i = $#; i >= 1; i--)); do input "key ${!i} up"; done
}
SUPER=125
SHIFT=42
ALT=56
UP=103
LEFT=105
RIGHT=106
DOWN=108
M=50
SPACE=57
KEY_1=2
KEY_2=3

# The windows of the host (HW1): the first one gets a host window with the
# key "host" (alone on the tag, it fills the output: the bar shows its tag
# and its tab, HW12), the second one joins it as its active tab, and a
# window of the sandbox gets a host window of its own, with the key of the
# sandbox.
open host --decoration
expect_state host "width=" "the window on the host has a configure"
expect_log "created for host" "the window on the host gets a host window with the key host"
expect_log "tag \(host\) at" "the tab bar of the window on the host has the tag host"
open host2 --decoration
expect_log "tab 1 \(host2\) at" "the second window on the host is the tab 1 of the host window of the first one"
expect_state host2 "activated=1" "the new tab of the host window of the host shows and has the focus"
expect_state host "activated=0" "the first window on the host is a hidden tab"
if [ "$(log_count "created for host")" -eq 1 ]; then
  echo "ok: the two windows on the host share one host window"
else
  echo "FAIL: the two windows on the host share one host window ($(log_count "created for host") host windows with the key host)"
  failed=1
fi
if [ "$(field host width)" = "$(field host2 width)" ] && [ "$(field host height)" = "$(field host2 height)" ]; then
  echo "ok: the tabs of the host window of the host have its geometry ($(field host width)x$(field host height))"
else
  echo "FAIL: the tabs of the host window of the host differ: host $(field host width)x$(field host height), host2 $(field host2 width)x$(field host2 height)"
  failed=1
fi
close host2
expect_state host "activated=1" "the other tab shows with the focus when the tab of the host closes"
in_sandbox w1
expect_state w1 "width=.*activated=1|activated=1.*width=" "the first window of the sandbox shows"
expect_log "created for work" "the window of the sandbox gets a host window of its own, with the key of the sandbox"
in_sandbox w2
expect_state w2 "width=" "the second window of the sandbox has a configure"

# The second window joins the host window of the first one, as its active
# tab: the first one hides.
expect_log "joins as tab 1 of 2" "the second window of the sandbox joins the host window of the first one"
expect_state w2 "activated=1" "the new tab shows and has the focus"
expect_state w1 "activated=0" "the first tab is hidden"
if [ "$(field w1 width)" = "$(field w2 width)" ] && [ "$(field w1 height)" = "$(field w2 height)" ]; then
  echo "ok: the tabs have the geometry of the host window ($(field w2 width)x$(field w2 height))"
else
  echo "FAIL: the tabs differ in geometry: w1 $(field w1 width)x$(field w1 height), w2 $(field w2 width)x$(field w2 height)"
  failed=1
fi
sleep 1
grim "$work/tabs.png"
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/tabs.png" "$TEST_SCREENSHOT_DIR/"
fi
host_height=$(field w2 height)

# The keyboard: the previous tab shows.
start_input
chord $SUPER $ALT $LEFT
expect_state w1 "activated=1" "tab_focus reverse: the first tab shows"
expect_state w2 "activated=0" "the second tab is hidden"
chord $SUPER $ALT $RIGHT
expect_state w2 "activated=1" "tab_focus forward: the second tab shows again"

# The pointer: a click on the first tab. The place of a tiled window starts
# with its tab bar (23 rows), below the bar of kwm (23 rows, at the top:
# the height of the title bar of a host window); the tag is before the
# tabs, and the log of tab_row gives the place of each tab in the title bar.
read -r win_x win_y <<<"$(window_place w2)"
bar_height=23
tab0=$(grep -E "tab 0 \(w1\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-([0-9]+).*/\1 \2/')
read -r tab0_x0 tab0_x1 <<<"$tab0"
echo "click on the tab 0 at $((win_x + (tab0_x0 + tab0_x1) / 2)), $((bar_height + win_y + 12)) (the place of w2: $win_x, $win_y; the tab: $tab0_x0-$tab0_x1)"
input "move $((win_x + (tab0_x0 + tab0_x1) / 2)) $((bar_height + win_y + 12))"
input "press"
input "release"
expect_state w1 "activated=1" "a click on the first tab shows it"
expect_state w2 "activated=0" "the second tab hides after the click"

# tab_detach: the first window leaves and gets a host window of its own in
# the stack, next to the other one: two windows in the stack, half as tall.
chord $SUPER $ALT $DOWN
expect_log "detach from" "tab_detach: the window leaves its host window"
expect_state w2 "activated=0" "the other tab stays hidden: it is not focused"
for _ in $(seq 50); do
  [ "$(field w1 height)" != "$host_height" ] && break
  sleep 0.1
done
if [ "$(field w1 height)" -lt "$host_height" ]; then
  echo "ok: the detached window has a place of its own ($(field w1 height) < $host_height)"
else
  echo "FAIL: the detached window keeps the height of the host window ($(field w1 height))"
  failed=1
fi

# A drag of a window by its title bar onto the tab bar of a host window of
# its sandbox: the window becomes a tab of it (a window floats while the
# pointer moves it; the drop makes it tiled again). The press is on the
# empty part of the tab bar of w1 (its only tab is at the left); the
# place of w2 changes when w1 floats (w2 is alone in the stack then).
read -r w1_x w1_y <<<"$(window_place w1)"
input "move $((w1_x + $(field w1 width) / 2)) $((bar_height + w1_y + 12))"
input "press"
input "move $((w1_x + $(field w1 width) / 2 + 60)) $((bar_height + w1_y + 80))"
expect_state w1 "tiled=0" "the window floats while the pointer moves it"
read -r w2_x w2_y <<<"$(window_place w2)"
input "move $((w2_x + 300)) $((bar_height + w2_y + 12))"
input "release"
expect_log "drop .*: tab 1 of" "a drop on the tab bar of the other host window: the window becomes its tab"
expect_state w1 "tiled=1.*activated=1|activated=1.*tiled=1" "the dropped window is tiled, the active tab, with the focus"
for _ in $(seq 50); do
  [ "$(field w1 height)" = "$host_height" ] && break
  sleep 0.1
done
if [ "$(field w1 height)" = "$host_height" ]; then
  echo "ok: the dropped window has the place of the host window"
else
  echo "FAIL: the dropped window has the height $(field w1 height), not $host_height"
  failed=1
fi
# Out again, for the next step.
chord $SUPER $ALT $DOWN
expect_log_count "detach from" 2 "tab_detach: the window leaves its host window again"

# tab_attach: the window joins the host window again.
chord $SUPER $ALT $UP
expect_log "attach to" "tab_attach: the window joins the host window of its sandbox"
expect_state w1 "activated=1" "the attached window is the active tab"
for _ in $(seq 50); do
  [ "$(field w1 height)" = "$host_height" ] && break
  sleep 0.1
done
if [ "$(field w1 height)" = "$host_height" ]; then
  echo "ok: the host window has its place again"
else
  echo "FAIL: the host window has the height $(field w1 height), not $host_height"
  failed=1
fi

# The host and the sandbox stay apart (HW1): the host window of the host
# is the only one with the key host, and its only tab now is the window on
# the host (host2 closed): the windows that joined it, minus the windows
# that left it (a window whose sandbox came after a first read leaves it).
# host.zig writes the window of a tab after the host window, without the
# brackets of a subject ("<host@...> window@... joins as tab 1 of 2",
# "<host@...> window@... leaves, 1 tabs in pane 1"); the brackets go back
# on for the comparison with window_ptr. sed prints only the lines that
# match: a line of another format gives no tab, not the whole line.
host_host=$(grep -E "created for host" "$work/river.log" | head -1 | sed -E 's/.*(<host@[^>]+>).*/\1/')
joined=$(grep -F "$host_host" "$work/river.log" | grep -E " joins as tab " | sed -nE 's/.* (window@[^ ]+) joins as tab .*/<\1>/p' | sort -u)
left=$(grep -F "$host_host" "$work/river.log" | grep -E " leaves, " | sed -nE 's/.* (window@[^ ]+) leaves, .*/<\1>/p' | sort -u)
tabs_now=$(comm -23 <(echo "$joined") <(echo "$left") | tr '\n' ' ')
if [ "$(log_count "created for host")" -eq 1 ] && [ "$tabs_now" = "$(window_ptr host) " ]; then
  echo "ok: the window on the host is the only tab of the host window of the host"
else
  echo "FAIL: the tabs of the host window of the host $host_host: $tabs_now (expected $(window_ptr host); joined: $(tr '\n' ' ' <<<"$joined"))"
  failed=1
fi

# A maximized host window has no title bar: the bar shows its tabs.
chord $SUPER $M
expect_state w1 "maximized=1" "the host window is maximized"
expect_log "tabs of .* in the bar" "the bar shows the tabs of the maximized host window"
sleep 1
grim "$work/tabs-bar.png"
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/tabs-bar.png" "$TEST_SCREENSHOT_DIR/"
fi

# A drag from the title area of the bar moves the maximized host window
# with all its tabs (HW21): the maximized state ends for the host window,
# both tabs float as one host window at two thirds of the area below the
# bar (DR1; remember_floating_geometry is false), the active tab stays
# active, and no tab leaves or joins a host window. The press is on the
# empty part of the title area, after the tabs: bar.draw_tabs logs the span
# of the row in the dynamic component of the bar and the width of the tags
# before it (the output has the scale 1: a physical pixel is a logical
# pixel). Before this rule, the active tab left alone at that size, and
# the other tab stayed in the layout.
bar_row=$(grep -E "tabs of pane [0-9]+ of .* in the bar, [0-9]+ to [0-9]+, after [0-9]+ of the tags" "$work/river.log" | tail -1 | sed -E 's/.*in the bar, ([0-9]+) to ([0-9]+), after ([0-9]+) of the tags.*/\1 \2 \3/')
read -r row_x0 row_x1 tags_width <<<"$bar_row"
press_x=$((tags_width + row_x1 - 20))
echo "press on the empty part of the title area of the bar at $press_x, 11 (the row: $row_x0-$row_x1, after $tags_width)"
detach_height=$(( (720 - bar_height) * 2 / 3 ))
joins=$(log_count "joins as tab")
leaves=$(log_count "leaves, ")
floats=$(log_count "floating: true with 2 tabs")
unmaximized=$(log_count "toggle maximize: false")
input "move $press_x 11"
input "press"
input "move $((press_x - 100)) 300"
expect_state w1 "^maximized=0 activated=1 .* tiled=0 .* width=853 height=$detach_height$" \
  "the drag from the bar: the host window floats, not maximized, at two thirds of the area, w1 active"
expect_state w2 "^maximized=0 activated=0 .* tiled=0 .* width=853 height=$detach_height$" \
  "the hidden tab floats with it, at the same size"
expect_log_count "floating: true with 2 tabs" $((floats + 1)) "the host window floats with its 2 tabs"
expect_log_count "toggle maximize: false" $((unmaximized + 1)) "the maximized state ends"
if [ "$(log_count "joins as tab")" -eq "$joins" ] && [ "$(log_count "leaves, ")" -eq "$leaves" ]; then
  echo "ok: no tab left or joined a host window on the drag from the bar"
else
  echo "FAIL: a tab left or joined a host window on the drag from the bar ($(log_count "joins as tab") joins, were $joins; $(log_count "leaves, ") leaves, were $leaves)"
  failed=1
fi
# The release at the left edge tiles the host window again with both tabs,
# as the master window (DR2, HW21), for the next steps.
masters=$(log_count "drop .*: master")
input "move 4 300"
input "release"
expect_log_count "drop .*: master" $((masters + 1)) "the release at the left edge: the host window is tiled again"
expect_state w1 "^maximized=0 activated=1 .* tiled=1 " "the host window is tiled again with w1 active, not maximized"
expect_state w2 "^maximized=0 activated=0 .* tiled=1 " "the other tab is tiled with it"

# A change of the tags of a tab moves the host window with all its tabs
# (HW23): w1 (the active tab) and w2 go to the tag 2 together, the active
# tab stays active, and no tab leaves or joins a host window.
joins=$(log_count "joins as tab")
chord $SUPER $SHIFT $KEY_2
expect_log_count "set tag: 10$" 2 "both tabs take the tag 2"
chord $SUPER $KEY_2
expect_state w1 "activated=1" "the active tab shows on the tag 2 with the focus"
expect_state w2 "activated=0" "the other tab is hidden on the tag 2"
if [ "$(log_count "joins as tab")" -eq "$joins" ]; then
  echo "ok: the host window moved as one: no tab left or joined a host window"
else
  echo "FAIL: a tab left or joined a host window on the change of tags ($(log_count "joins as tab") joins, were $joins)"
  failed=1
fi
# Back on the tag 1, for the next steps.
chord $SUPER $SHIFT $KEY_1
chord $SUPER $KEY_1
expect_state w1 "activated=1" "the host window is back on the tag 1 with its active tab"

# A tab closes: the other tab shows, with the focus.
close w1
expect_state w2 "activated=1" "the other tab shows when the active tab closes"
expect_log "leaves, 1 tabs" "the host window has one tab"

# A host window of one tab moves with its tab to the new tags (HW23): it
# stays a host window, so a maximized window shows its tab in the bar
# there, with or without the maximized state.
chord $SUPER $M
expect_state w2 "maximized=1" "the host window of one tab is maximized"
joins=$(log_count "joins as tab")
bar_tabs=$(log_count "tabs of .* in the bar")
chord $SUPER $SHIFT $KEY_2
chord $SUPER $KEY_2
expect_state w2 "maximized=1.*activated=1|activated=1.*maximized=1" "the window shows on the tag 2, maximized"
if [ "$(log_count "joins as tab")" -eq "$joins" ]; then
  echo "ok: the host window moved with its tab: no new host window"
else
  echo "FAIL: the tab left or joined a host window on the change of tags"
  failed=1
fi
expect_log_count "tabs of .* in the bar" $((bar_tabs + 1)) "the bar shows the tab of the moved window"
# Alone on the tag, the window fills the output: the client sees it
# maximized either way, so the log of kwm tells the state.
unmaximized=$(log_count "toggle maximize: false")
chord $SUPER $M
expect_log_count "toggle maximize: false" $((unmaximized + 1)) "the window is not maximized"
bar_tabs=$(log_count "tabs of .* in the bar")
maximized=$(log_count "toggle maximize: true")
chord $SUPER $M
expect_log_count "toggle maximize: true" $((maximized + 1)) "the window is maximized again"
expect_log_count "tabs of .* in the bar" $((bar_tabs + 1)) "the bar shows the tab after the change of the maximized state"

# A floating window above the maximized host window takes the focus
# (WS15): the bar keeps the tag and the tab of the host window in its
# title area (BR12), not the title of the focused floating window. The
# focus ends the maximized state (WS8); alone on the tag, the host window
# still fills the output, thus it holds the title area. bar.draw_title
# logs the window of the bar at each draw.
shown=$(log_count "in the title area")
open dialog --fixed --decoration
expect_state dialog "tiled=0.*activated=1|activated=1.*tiled=0" "a floating window on the host shows, with the focus"
expect_state w2 "activated=0" "the host window has no focus"
expect_log_count "toggle maximize: false" $((unmaximized + 2)) "the focus of the floating window ends the maximized state (WS8)"
expect_log_count "in the title area" $((shown + 1)) "the bar drew its title area again"
sleep 1
last_shown=$(grep -E "shows <window@[^>]+> in the title area" "$work/river.log" | tail -1 | sed -E 's/.*shows (<window@[^>]+>) in the title area.*/\1/')
if [ -n "$last_shown" ] && [ "$last_shown" = "$(window_ptr w2)" ]; then
  echo "ok: the bar shows the host window that fills the output, not the focused floating window (BR12)"
else
  echo "FAIL: the bar shows '$last_shown', not the host window $(window_ptr w2) (BR12)"
  failed=1
fi
close dialog
expect_state w2 "activated=1" "the focus returns to the host window"

# Floating windows are host windows too: a window that floats gets a host
# window of its own (its tab bar stays), a new window joins only a host
# window with its floating state, and a floating window dropped on the tab
# bar of another floating host window of its sandbox becomes its tab. The
# tab bar of a floating window is above its place (with the border around
# it): a window that floats at the top goes down first, by the border of
# the configuration and the tab bar (23), so the bar of kwm does not hide
# its tab bar. The window is not maximized (the focus of the dialog ended
# the state), for the floating steps.
own=$(log_count "joins as tab 0 of 1")
chord $SUPER $SHIFT $SPACE
expect_state w2 "tiled=0" "the window floats"
expect_log_count "joins as tab 0 of 1" $((own + 1)) "the floating window gets a host window of its own"
expect_log "goes down to [0-9]+ to show its title bar" "the window at the top goes down to show its tab bar"
# super_drag <x> <y> <dx> <dy>: Super and the left button move the window
# under the pointer.
super_drag() {
  input "key $SUPER down"
  input "move $1 $2"
  input "press"
  input "move $(($1 + $3 / 2)) $(($2 + $4 / 2))"
  input "move $(($1 + $3)) $(($2 + $4))"
  input "release"
  input "key $SUPER up"
}
in_sandbox w3
expect_state w3 "tiled=1.*activated=1|activated=1.*tiled=1" "a new window of the sandbox is tiled, with the focus"
expect_log_count "joins as tab 0 of 1" $((own + 2)) "the new window gets a host window of its own: the floating one does not take it"
chord $SUPER $SHIFT $SPACE
expect_state w3 "tiled=0" "the new window floats"
# w3 covers w2 (both have the size of the output): Super and the left
# button (pointer_move) move it down, off the tab bar of w2.
super_drag 640 400 0 300
sleep 0.5
read -r w3_x w3_y <<<"$(window_place w3)"
read -r w2_x w2_y <<<"$(window_place w2)"
echo "the floating windows: w2 at $w2_x, $w2_y; w3 at $w3_x, $w3_y"
if [ "$w2_y" -gt 0 ] && [ "$w3_y" -gt "$w2_y" ]; then
  echo "ok: the floating windows are below the top, w3 below w2"
else
  echo "FAIL: the floating windows are below the top, w3 below w2 (w2 at $w2_y, w3 at $w3_y)"
  failed=1
fi
# The press on the empty part of the tab bar of w3 (its tab is at the
# left), the release on the tab bar of w2.
input "move $((w3_x + $(field w3 width) / 2)) $((bar_height + w3_y - 12))"
input "press"
input "move $((w3_x + $(field w3 width) / 2 + 20)) $((bar_height + w3_y - 12 - 60))"
input "move $((w2_x + 300)) $((bar_height + w2_y - 12))"
input "release"
expect_log_count "drop .*: tab 1 of" 2 "a drop on the tab bar of the floating host window: the window becomes its tab"
expect_state w3 "tiled=0.*activated=1|activated=1.*tiled=0" "the dropped window is floating, the active tab, with the focus"
expect_state w2 "activated=0" "the other tab of the floating host window is hidden"
if [ "$(field w2 width)" = "$(field w3 width)" ] && [ "$(field w2 height)" = "$(field w3 height)" ]; then
  echo "ok: the tabs of the floating host window have its geometry ($(field w3 width)x$(field w3 height))"
else
  echo "FAIL: the tabs of the floating host window differ: w2 $(field w2 width)x$(field w2 height), w3 $(field w3 width)x$(field w3 height)"
  failed=1
fi

# The pointer operation of a tab (FEATURES.md DR7, HW9; proofs/pointer-op):
# a press on the tab of a fullscreen window shows it and starts no move,
# and the close of that window while the button is down ends the
# operation: a motion after the close changes nothing, and kwm stays. The
# crash of 2026-12-24: kwm gave the motion to the focused window, which
# had no operation (`reached unreachable code` in rwm_seat_listener).
F=33
# The floating host window of w2 and w3 has the size of the output and is
# above the tiled windows: it goes first, so the presses below reach the
# title bar of the tiled host window.
close w2
close w3
sleep 1
# A tiled window on the host first: alone on the tag, a host window fills
# the output, has no title bar, and the bar shows its tabs (HW12); with it,
# the host window of the sandbox shares the output and has a title bar.
open plain --decoration
expect_state plain "width=.*activated=1|activated=1.*width=" "a tiled window on the host, with the focus"
in_sandbox w4
expect_state w4 "tiled=1.*activated=1|activated=1.*tiled=1" "a new tiled window of the sandbox, with the focus"
chord $SUPER $SHIFT $F
expect_state w4 "width=1280 height=720" "the window is fullscreen: it has the size of the output"
in_sandbox w5
expect_state w5 "activated=1" "the next window joins the host window of the fullscreen one as the active tab"
expect_state w4 "activated=0" "the fullscreen tab is hidden"
read -r w5_x w5_y <<<"$(window_place w5)"
tab4=$(grep -E "tab [0-9]+ \(w4\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-([0-9]+).*/\1 \2/')
read -r tab4_x0 tab4_x1 <<<"$tab4"
echo "press on the tab of w4 at $((w5_x + (tab4_x0 + tab4_x1) / 2)), $((bar_height + w5_y + 12))"
input "move $((w5_x + (tab4_x0 + tab4_x1) / 2)) $((bar_height + w5_y + 12))"
input "press"
expect_state w4 "activated=1" "a press on the tab of the fullscreen window shows it"
ops=$(log_count "op begin for")
close w4
input "move $((w5_x + 200)) $((bar_height + w5_y + 200))"
input "release"
expect_state w5 "activated=1" "after the close of the fullscreen tab, the other tab shows and has the focus"
if grep -q "panic" "$work/river.log"; then
  echo "FAIL: kwm panicked after the close of a tab during a press"
  failed=1
else
  echo "ok: kwm runs after the close of a tab during a press"
fi
if [ "$(log_count "op begin for")" -eq "$ops" ]; then
  echo "ok: the press on the tab of a fullscreen window started no operation"
else
  echo "FAIL: the press on the tab of a fullscreen window started an operation"
  failed=1
fi

# The cancel (DR7): a press on the tab of a tiled window starts a move of
# that window; its close while the button is down cancels the operation,
# and the next manage sequence ends it with river. The motion and the
# release after the close change nothing.
in_sandbox w6
expect_state w6 "activated=1" "a new window joins the host window as the active tab"
expect_state w5 "activated=0" "the other tab is hidden"
read -r w6_x w6_y <<<"$(window_place w6)"
tab5=$(grep -E "tab [0-9]+ \(w5\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-([0-9]+).*/\1 \2/')
read -r tab5_x0 tab5_x1 <<<"$tab5"
input "move $((w6_x + (tab5_x0 + tab5_x1) / 2)) $((bar_height + w6_y + 12))"
input "press"
expect_state w5 "activated=1" "a press on the tab of a tiled window shows it"
expect_log_count "op begin for" $((ops + 1)) "the press starts a move of the window of the tab"
close w5
expect_log "closes: cancel its operation" "the close of the window cancels its operation"
input "move $((w6_x + 300)) $((bar_height + w6_y + 300))"
input "release"
expect_state w6 "activated=1" "the other tab shows and has the focus after the close"
if grep -q "panic" "$work/river.log"; then
  echo "FAIL: kwm panicked after the close of the window of an operation"
  failed=1
else
  echo "ok: kwm runs after the close of the window of an operation"
fi

# A move of the host window (FEATURES.md HW21, HW22): a press on the tag of
# the tab bar (before the first tab) moves the host window with all its
# tabs. A tiled host window of two tabs floats with both when the pointer
# goes far enough; released at the left edge, both are tiled again, as the
# master window; dropped on the tab bar of another host window of the
# sandbox, both tabs go there, in their order, the active one active and
# focused, and the moved host window goes.
in_sandbox w7
expect_state w7 "activated=1" "a new window joins the host window of w6 as the active tab"
expect_state w6 "activated=0" "w6 is a hidden tab"
# tag_press <window of the tab bar> <dy>: the pointer on the tag of the
# tab bar of the host window that shows <window>: half way to the first
# tab (of a tab bar of the sandbox, w<n>: the windows of the host have tab
# bars too, with the tag "host"); <dy> is the offset of the tab bar from
# the place (12 for a tiled window, -12 for a floating one).
tag_press() {
  local x y t0
  read -r x y <<<"$(window_place "$1")"
  t0=$(grep -E "tab 0 \(w[0-9]+\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-.*/\1/')
  echo "press on the tag of the tab bar of $1 at $((x + t0 / 2)), $((bar_height + y + $2)) (the first tab at $t0)" >&2
  input "move $((x + t0 / 2)) $((bar_height + y + $2))"
  input "press"
}
tag_press w7 12
input "move $(($(window_place w7 | cut -d' ' -f1) + 60)) $((bar_height + 200))"
expect_state w7 "tiled=0" "the host window floats when the pointer moves its tag far enough"
expect_state w6 "tiled=0" "the hidden tab floats with it: the host window keeps its tabs"
if ! grep -qE "<window@[^>]+> detach from" <(tail -20 "$work/river.log") && grep -qE "floating: true with 2 tabs" "$work/river.log"; then
  echo "ok: the host window floats with its 2 tabs"
else
  echo "FAIL: the host window floats with its 2 tabs"
  failed=1
fi
input "move 400 300"
input "release"
sleep 0.5
expect_state w7 "tiled=0.*activated=1|activated=1.*tiled=0" "released away from the edges, the host window stays floating, w7 active"
expect_state w6 "tiled=0.*activated=0|activated=0.*tiled=0" "w6 is still its hidden tab"
if [ "$(field w6 width)" = "$(field w7 width)" ] && [ "$(field w6 height)" = "$(field w7 height)" ]; then
  echo "ok: the floating tabs have the geometry of the host window ($(field w7 width)x$(field w7 height))"
else
  echo "FAIL: the floating tabs differ in geometry: w6 $(field w6 width)x$(field w6 height), w7 $(field w7 width)x$(field w7 height)"
  failed=1
fi
# At the left edge: tiled again with both tabs, as the master window.
masters=$(log_count "drop .*: master")
tag_press w7 -12
input "move 200 300"
input "move 4 300"
input "release"
expect_log_count "drop .*: master" $((masters + 1)) "a drop at the left edge"
expect_state w7 "tiled=1.*activated=1|activated=1.*tiled=1" "the host window is tiled again, w7 active"
expect_state w6 "tiled=1" "the hidden tab is tiled with it"
# Another host window of the sandbox: w8 joins, and tab_detach gives it a
# host window of its own. Then the host window of w6 and w7 goes onto the
# tab bar of w8.
in_sandbox w8
expect_state w8 "activated=1" "w8 joins the host window as the active tab"
chord $SUPER $ALT $DOWN
expect_log_count "detach from" 3 "tab_detach: w8 gets a host window of its own"
expect_state w8 "activated=1" "w8 has the focus in its own host window"
sleep 0.5
# The host window of w6 and w7 shows w7 (the active tab).
expect_state w7 "activated=0" "w7 shows, without the focus"
tag_press w7 12
read -r w7_x w7_y <<<"$(window_place w7)"
input "move $((w7_x + 60)) $((bar_height + w7_y + 120))"
expect_state w7 "tiled=0" "the host window floats for the move"
read -r w8_x w8_y <<<"$(window_place w8)"
input "move $((w8_x + $(field w8 width) - 30)) $((bar_height + w8_y + 12))"
input "release"
expect_log "2 tabs merge into" "the drop on the tab bar of w8: the host window merges with its tabs"
expect_state w7 "tiled=1.*activated=1|activated=1.*tiled=1" "the active tab of the moved host window is the active tab, tiled, with the focus"
expect_state w6 "tiled=1.*activated=0|activated=0.*tiled=1" "the other tab is a hidden tab of the target"
expect_state w8 "activated=0" "the tab of the target hides"
tabs_after=$(grep -E "tab [0-9]+ \((w6|w7|w8)\) at" "$work/river.log" | tail -3 | sed -E 's/.*tab ([0-9]+) \(([a-z0-9]+)\).*/\1:\2/' | sort | tr '\n' ' ')
if [ "$tabs_after" = "0:w8 1:w6 2:w7 " ]; then
  echo "ok: the tab bar shows w8, w6, w7: the moved tabs after w8, in their order"
else
  echo "FAIL: the tab bar shows w8, w6, w7 in their order (got: $tabs_after)"
  failed=1
fi

# A middle click on a tab closes the window of the tab (FEATURES.md HW24):
# a press and a release of the middle button on the same tab, on an
# inactive tab (the active tab stays) and on the active tab (the other tab
# shows, HW5). A middle press starts no move and shows no tab, a release on
# another tab closes nothing, and a middle click on the tag does nothing.
# The test clients stop at the close request. The host window of w8, w6
# and w7 (w7 active) is tiled, with its tab bar.
# tab_center <name>: the x of the center of the tab of <name> in the last
# row that the log has (the title bar, or the bar).
tab_center() {
  grep -E "tab [0-9]+ \($1\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-([0-9]+).*/\1 \2/' | awk '{ print int(($1 + $2) / 2) }'
}
# expect_runs <name> <description>: the client of the window still runs.
expect_runs() {
  sleep 0.5
  if kill -0 "${client[$1]}" 2>/dev/null; then
    echo "ok: $2"
  else
    echo "FAIL: $2 (the client of window $1 stopped)"
    failed=1
  fi
}
read -r w7_x w7_y <<<"$(window_place w7)"
ops=$(log_count "op begin for")
# The press on the tab of w6, the release on the tab of w7.
input "move $((w7_x + $(tab_center w6))) $((bar_height + w7_y + 12))"
input "press middle"
input "move $((w7_x + $(tab_center w7))) $((bar_height + w7_y + 12))"
input "release middle"
expect_runs w6 "a middle release on another tab than the pressed one closes nothing"
expect_state w6 "activated=0" "a middle press shows no tab: w6 stays hidden"
expect_state w7 "activated=1" "the active tab stays active"
# A middle click on the inactive tab of w6.
input "move $((w7_x + $(tab_center w6))) $((bar_height + w7_y + 12))"
input "press middle"
input "release middle"
expect_exit w6 "a middle click on an inactive tab closes its window"
expect_state w7 "activated=1" "the active tab stays after the close of an inactive tab"
# A middle press on the tag, the pointer far away, the release: no move.
t0=$(grep -E "tab 0 \([a-z0-9]+\) at [0-9]+-[0-9]+" "$work/river.log" | tail -1 | sed -E 's/.* at ([0-9]+)-.*/\1/')
input "move $((w7_x + t0 / 2)) $((bar_height + w7_y + 12))"
input "press middle"
input "move $((w7_x + 60)) $((bar_height + 300))"
input "release middle"
expect_state w7 "tiled=1.*activated=1|activated=1.*tiled=1" "a middle press on the tag moves nothing: the host window stays tiled"
if [ "$(log_count "op begin for")" -eq "$ops" ]; then
  echo "ok: the middle presses started no operation"
else
  echo "FAIL: a middle press started an operation"
  failed=1
fi
# A middle click on the active tab of w7: w8 shows.
input "move $((w7_x + $(tab_center w7))) $((bar_height + w7_y + 12))"
input "press middle"
input "release middle"
expect_exit w7 "a middle click on the active tab closes its window"
expect_state w8 "activated=1" "the other tab shows with the focus after the close of the active tab (HW5)"

# In the bar of a maximized host window (HW12): a middle click on a tab
# there closes its window too. The x of a tab in the bar: its place in
# the row (the log of tab_row, in the dynamic component of the bar) after
# the width of the tags before that component (the log of bar.draw_tabs,
# as the drag from the bar above; the output has the scale 1).
in_sandbox w9
expect_state w9 "activated=1" "a new window joins the host window of w8 as the active tab"
bar_tabs=$(log_count "tabs of pane .* in the bar")
chord $SUPER $M
expect_state w9 "maximized=1" "the host window is maximized"
expect_log_count "tabs of pane .* in the bar" $((bar_tabs + 1)) "the bar shows the tabs of the maximized host window"
sleep 0.5
bar_x=$(grep -E "tabs of pane [0-9]+ of .* in the bar, [0-9]+ to [0-9]+, after [0-9]+ of the tags" "$work/river.log" | tail -1 | sed -E 's/.*after ([0-9]+) of the tags.*/\1/')
echo "middle click on the tab of w8 in the bar at $((bar_x + $(tab_center w8))), 12 (the dynamic component at $bar_x)"
input "move $((bar_x + $(tab_center w8))) 12"
input "press middle"
input "release middle"
expect_exit w8 "a middle click on a tab in the bar closes its window (HW12)"
expect_state w9 "activated=1" "the other tab keeps the focus"

# The maximized state belongs to the host window (HW20): the focus of the
# hidden tab by a click on it in the bar keeps the host window maximized.
# Until 2026-12-26 the state stayed with the tab that hid (the focus of
# another window ends it, WS8, but the window of the focus was the tab that
# shows): the host window lost the maximized state at the click. The new
# window w10 takes the focus, which ends the maximized state (WS8), and
# joins the host window; Super+M maximizes the host window again.
in_sandbox w10
expect_state w10 "activated=1" "a new window joins the host window of w9 as its active tab"
chord $SUPER $M
expect_state w10 "^maximized=1 activated=1 " "the host window is maximized with w10"
expect_state w9 "^maximized=0 activated=0 " "the hidden tab is not maximized"
sleep 0.5
echo "click on the tab of w9 in the bar at $((bar_x + $(tab_center w9))), 12"
input "move $((bar_x + $(tab_center w9))) 12"
input "press"
input "release"
expect_state w9 "^maximized=1 activated=1 " "a click on the hidden tab in the bar shows it, and the host window stays maximized (HW12, HW20)"
expect_state w10 "^maximized=0 activated=0 " "the tab that hides is not maximized"

# A drag of a tab in the bar moves that tab alone (HW21): w10 leaves the
# host window and floats at two thirds of the area below the bar (DR1),
# not maximized; the host window stays maximized with w9. Until 2026-12-26
# the drag of a tab in the bar moved the host window with all its tabs.
sleep 0.5
tab_x=$((bar_x + $(tab_center w10)))
echo "press on the tab of w10 in the bar at $tab_x, 12"
leaves=$(log_count "leaves, ")
input "move $tab_x 12"
input "press"
input "move $((tab_x + 40)) 300"
expect_state w10 "^maximized=0 activated=1 .* tiled=0 .* width=853 height=$detach_height$" \
  "the drag of a tab in the bar: its window floats alone, not maximized, at two thirds of the area"
expect_state w9 "^maximized=1 .* tiled=1 " "the host window stays maximized with the other tab (HW20)"
expect_log_count "leaves, " $((leaves + 1)) "the tab leaves the host window"
input "move $((tab_x + 40)) 400"
input "release"
expect_state w10 "tiled=0" "the release in the middle of the output keeps the window floating"
expect_state w9 "^maximized=1 " "the host window is still maximized after the release"

# The lone tab of a maximized host window: its drag floats the window, as
# the drag of the host window (HW21).
sleep 0.5
input "move $((bar_x + $(tab_center w9))) 12"
input "press"
input "move $((bar_x + $(tab_center w9) + 40)) 300"
expect_state w9 "^maximized=0 activated=1 .* tiled=0 .* width=853 height=$detach_height$" \
  "the drag of the lone tab in the bar floats its window, not maximized"
input "release"

# With TEST_SCREENSHOT_DIR, the log of kwm goes there too.
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/river.log" "$TEST_SCREENSHOT_DIR/river.log"
fi
if [ "$failed" -ne 0 ]; then
  echo "kwm-test-$TEST_NAME: FAILED" >&2
  grep -E "host|tab|rendering|seat|floating|goes down|maximize" "$work/river.log" | grep -vE "append key binding" | tail -80 >&2
  exit 1
fi
echo "kwm-test-$TEST_NAME: passed"
