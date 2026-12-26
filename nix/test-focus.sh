# Tests the keyboard focus that kwm gives to windows: river with the headless
# backend of wlroots, kwm with config.def.zon (sloppy_focus = true) and the
# windows of test-client.py. Run it with the environment of `kwm-test-focus`
# in tests.nix.
#
# Usage: kwm-test-focus
set -euo pipefail

TEST_NAME=focus

# shellcheck source=test-lib.sh
source "$TEST_LIB"

# The headless output has 1280x720 pixels. With two windows, the tile layout
# puts the new window on the left and the first window on the right.
left_x=300
right_x=1000
y=300

start_input

open a
expect_state a " activated=1 keyboard=1 " "the first window has the focus"
open b
expect_state b " activated=1 keyboard=1 " "the new window has the focus"
expect_state a " activated=0 keyboard=0 " "the first window loses the focus"
close b
expect_state a "^maximized=1 activated=1 keyboard=1 " "after a close of the focused window, the last window gets the focus"
close a

# Brave: a tab goes from window a into window b. The tab is a drag from a, and
# a closes after the drop. During the drag, the pointer over b gives b the
# focus of river (sloppy_focus), but wlroots drops the keyboard enter. Refer to
# src/lib/focus/refocus.zig.
open a --drag
expect_state a " activated=1 keyboard=1 " "the window with the tab has the focus"
open b
expect_state b " activated=1 keyboard=1 " "the other window has the focus"
input move "$right_x" "$y"
expect_state a " activated=1 keyboard=1 " "the pointer gives the focus to the window with the tab"
input press
input move "$left_x" "$y"
expect_state b " activated=1 " "during the drag, the pointer gives the focus of river to the other window"
input release
expect_exit a "the window of the tab closes after the drop"
expect_state b "^maximized=1 activated=1 keyboard=1 " "after the drop, the other window gets the keyboard"
close b

# A new floating window without a size: kwm shows it after its first commit
# (geometry_undefined), and then it must get the focus. The pointer waits on
# the bar.
input move 640 5
open a
expect_state a " activated=1 keyboard=1 " "the tiled window has the focus"
open f --fixed
expect_state f " activated=1 keyboard=1 .* tiled=0 " "a new floating window has the focus"
expect_state a " activated=0 keyboard=0 " "the tiled window loses the focus to the floating window"
close f
expect_state a " activated=1 keyboard=1 " "after a close of the floating window, the tiled window gets the focus"
close a

# All windows float: the pointer over a window does not focus it, a click
# does. Refer to src/lib/focus/hover.zig. Super+= with three windows (flex,
# LY13 of FEATURES.md) floats every window and puts them in two columns:
# the two newest windows at the left, one above the other, and the oldest
# one, a, at the right with the full height. The pointer waits on the bar.
input move 640 5
open a
expect_state a " activated=1 keyboard=1 " "the window has the focus"
open b
expect_state b " activated=1 keyboard=1 " "the second window has the focus"
open c
expect_state c " activated=1 keyboard=1 " "the new window has the focus"
wtype -s 200 -M logo -s 100 "=" -s 100 -m logo
expect_state a " tiled=0 " "Super+= with three windows floats the windows"
expect_state c " activated=1 keyboard=1 " "the new window keeps the focus after Super+="
input move "$right_x" "$y"
input move $((right_x + 20)) "$y"
sleep 1
expect_state a " activated=0 keyboard=0 " "when all windows float, the pointer does not focus a window"
expect_state c " activated=1 keyboard=1 " "when all windows float, the focused window keeps the focus"
input press
input release
expect_state a " activated=1 keyboard=1 " "when all windows float, a click focuses the window"

# Tiled windows again: Super+= with two windows tiles them, the newer one,
# b, at the left. The pointer focuses a window.
close c
wtype -s 200 -M logo -s 100 "=" -s 100 -m logo
expect_state b " tiled=1 " "Super+= with two windows tiles the windows"
input move "$left_x" "$y"
input move $((left_x + 20)) "$y"
expect_state b " activated=1 keyboard=1 " "with tiled windows, the pointer focuses a window"

if [ "$failed" -ne 0 ]; then
  echo "kwm-test-focus: the log of kwm:" >&2
  grep -E "focus|closed|pointer enter|interaction" "$work/river.log" | tail -60 >&2 || true
  exit 1
fi
echo "kwm-test-focus: all tests passed"
