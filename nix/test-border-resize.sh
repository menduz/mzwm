# Tests a resize of a window from its border. Run it with the environment of
# `kwm-test-border-resize` in tests.nix. Refer to src/lib/window/border_resize.zig.
#
# - A drag of the edge of a tiled window that faces the next column changes
#   the widths of the two columns (the mfact of the layout).
# - A drag of the other edges of a tiled window changes nothing: the
#   vertical resize is disabled.
# - A drag of an edge or of a corner of a floating window resizes it.
#
# config.def.zon has the tile layout with the master area at the left, one
# master window, mfact 0.6, an outer gap of 9 pixels, an inner gap of 10
# pixels, and a border of 2 pixels. The output is 1280x720. The test uses
# the raised style of the border (as mzde): each line of the border is a
# subsurface, with coordinates relative to the line.
#
# Usage: kwm-test-border-resize
#
# With TEST_SCREENSHOT_DIR, the test writes border-resize-fixed.png there:
# the screen with the window of fixed size.
set -euo pipefail

TEST_NAME=border-resize

TEST_KWM_CONFIG=$(sed 's/\.style = \.flat,/.style = .raised,/' "$TEST_DEFAULT_CONFIG")
grep -q '\.style = \.raised,' <<<"$TEST_KWM_CONFIG"

# No host windows in this test (HW13): with tabs, the windows of the host
# are host windows with a tab bar of 23 px (HW1, HW7); this test is about
# the title bar of a window (DC2).
TEST_KWM_CONFIG=$(python3 - "$TEST_KWM_CONFIG" <<'PY'
import sys
text = sys.argv[1]
tabs = ".tabs = .{\n        .enabled = true,"
assert text.count(tabs) == 1
print(text.replace(tabs, tabs.replace("true", "false")), end="")
PY
)

# shellcheck source=test-lib.sh
source "$TEST_LIB"

# field <name> <field>: a value of the state line of a window.
field() {
  sed -E "s/.* $2=([^ ]+).*/\1/" "$work/$1.state"
}

# near <value> <expected> <description>: the value is the expected value,
# plus or minus 1 pixel (the rounding of mfact).
near() {
  if [ "$1" -ge $(($2 - 1)) ] && [ "$1" -le $(($2 + 1)) ]; then
    echo "ok: $3 ($1)"
  else
    echo "FAIL: $3 ($1, expected $2)"
    failed=1
  fi
}

# wait_width <name> <old width>: wait until the width of the window changes.
wait_width() {
  for _ in $(seq 50); do
    [ "$(field "$1" width)" != "$2" ] && break
    sleep 0.1
  done
  sleep 0.5
}

start_input

open a --decoration
expect_state a "^maximized=1 " "a fills the output"
open b --decoration
expect_state a "^maximized=0 .* tiled=1 " "a goes to the stack"
for _ in $(seq 50); do
  [ "$(field b width)" -gt "$(field a width)" ] 2>/dev/null && break
  sleep 0.1
done
sleep 0.5

# The two columns have 1280 - 2*9 - 10 = 1252 pixels. The master column
# has 0.6 of them: 751 pixels, from x = 9. The border of 2 pixels is in the
# column: the window has 747 pixels.
master_width=$(field b width)
stack_width=$(field a width)
height=$(field b height)
near "$master_width" 747 "the master window has 0.6 of the space"

# The right edge of the master window: x = 9 + 751 - 1.
input move 759 400
input press
input move 809 400
input move 859 430
input release
wait_width b "$master_width"
# 0.6 + 100/1252 of the space: 851 pixels.
near "$(field b width)" 847 "a drag of the right edge of the master window makes the column wider"
near "$(field a width)" $((stack_width - 100)) "the stack column becomes narrower"
expect_state b " tiled=1 .* height=$height$" "the master window stays tiled, with its height"

# The left edge of the stack window: x = 9 + 851 + 10.
master_width=$(field b width)
input move 870 400
input press
input move 820 400
input move 770 380
input release
wait_width b "$master_width"
near "$(field b width)" 747 "a drag of the left edge of a stack window moves the same edge"

# The bottom edge of the master window: y = 720 - 9 - 1. No vertical
# resize.
master_width=$(field b width)
input move 300 710
input press
input move 300 650
input move 300 600
input release
sleep 1
expect_state b " tiled=1 .* width=$master_width height=$height$" \
  "a drag of the bottom edge of a tiled window does not change its size"

# The left edge of the master window is at the edge of the output: no
# resize.
input move 9 400
input press
input move 60 400
input release
sleep 1
expect_state b " tiled=1 .* width=$master_width height=$height$" \
  "a drag of an outer edge of a tiled window does not change its size"

# A floating window: Super and a drag with the left button moves it, and
# makes it floating, with its size. The title bar stays on the output.
input move 300 300
input key 125 down
input press
input move 350 320
input move 400 340
input release
input key 125 up
expect_state b " tiled=0 " "b floats"
width=$(field b width)
height=$(field b height)

# The caption of the focused window: a gradient over the width of the window
# (refer to captions in test-lib.sh). The title bar starts at the left end of
# the window, and has 19 pixels.
grim "$work/shot.png"
read -r bx by <<<"$(captions "$work/shot.png" 000080 1084d0 "$width" | head -1 | cut -d' ' -f1,2)"
echo "info: the title bar of b is at $bx, $by"

# The right edge of the border, out of the corners.
input move $((bx + width)) $((by + 19 + 100))
input press
input move $((bx + width + 20)) $((by + 19 + 120))
input move $((bx + width + 40)) $((by + 19 + 130))
input release
wait_width b "$width"
near "$(field b width)" $((width + 40)) "a drag of the right edge makes a floating window wider"
near "$(field b height)" "$height" "a drag of the right edge keeps the height"
width=$(field b width)

# The top left corner of the border, above the title bar.
input move $((bx - 1)) $((by - 1))
input press
input move $((bx - 11)) $((by - 11))
input move $((bx - 31)) $((by - 21))
input release
wait_width b "$width"
near "$(field b width)" $((width + 30)) "a drag of the top left corner makes a floating window wider"
near "$(field b height)" $((height + 20)) "a drag of the top left corner makes a floating window higher"

# The right edge to the left, farther than the width: the window keeps the
# minimum width of config.def.zon (resize.min_width = 200).
bx=$((bx - 30))
width=$(field b width)
input move $((bx + width)) $((by + 19 + 100))
input press
input move $((bx + width - 200)) $((by + 19 + 100))
input move 0 $((by + 19 + 100))
input release
wait_width b "$width"
near "$(field b width)" 200 "a resize does not make a window narrower than resize.min_width"

# A window with the same minimum and maximum size (300x200): the client does
# not let the size change. kwm makes it floating. A drag of its border does
# not resize it.
open c --fixed --decoration
expect_state c "^maximized=0 .* tiled=0 .* width=300 height=200$" "c floats with its size"
# kwm places the window after its first commit: wait for its caption.
cx=
for _ in $(seq 50); do
  grim "$work/shot.png"
  read -r cx cy <<<"$(captions "$work/shot.png" 000080 1084d0 300 | head -1 | cut -d' ' -f1,2)"
  [ -n "$cx" ] && break
  sleep 0.1
done
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/shot.png" "$TEST_SCREENSHOT_DIR/border-resize-fixed.png"
fi
if [ -z "$cx" ]; then
  echo "FAIL: the caption of c shows"
  exit 1
fi
echo "info: the title bar of c is at $cx, $cy"
input move $((cx + 300)) $((cy + 19 + 100))
input press
input move $((cx + 340)) $((cy + 19 + 120))
input move $((cx + 380)) $((cy + 19 + 140))
input release
input move $((cx + 300)) $((cy + 19 + 200))
input press
input move $((cx + 340)) $((cy + 19 + 240))
input release
expect_state c " width=300 height=200$" "a drag of the border of a window of fixed size does not resize it"

exit "$failed"
