# Tests the collapsed tray (tray.collapse): the bar shows only the items with
# a symbolic icon and the items that need attention, and all items while the
# pointer is on the tray. Then the menu of an item (TR8): a right click on
# the icon shows the GTK 3 menu of kwm-menu below the bar, the pointer opens
# its submenu, Escape closes it with the event "closed", and Down and Return
# choose the first entry with the event "clicked". Run it with the
# environment of `kwm-test-tray` in tests.nix. Refer to
# src/lib/tray/collapse.zig, src/wm/tray/menu.zig and
# src/menu-helper/kwm-menu.c.
#
# The items of test-tray.py have the icons of a small hicolor theme in the
# home of the test: a symbolic square (drawn in the color of the text,
# #a1a1a1), a red square and a green square. The red item has a dbusmenu.
#
# Usage: kwm-test-tray
set -euo pipefail

TEST_NAME=tray

# config.def.zon with the collapsed tray and the hicolor icon theme, and a
# script widget at the right of the clock: the symbolic icon "playsym" with
# the class "accent" (refer to src/wm/widgets/script.zig). The script waits
# for the icon theme below: kwm reads the icon theme at the first icon.
TEST_KWM_CONFIG=$(sed -e 's/\.collapse = false,/.collapse = true,/' \
  -e 's/\.icon_theme = "Adwaita",/.icon_theme = "hicolor",/' \
  -e 's/^            \.{ \.clock = \.{} },$/&\n            .{ .script = .{ .exec = "sleep 2; printf \x27%s\\\\n\x27 \x27{\\"icon\\":\\"playsym-symbolic\\",\\"class\\":\\"accent\\"}\x27; sleep 1000", .interval = 0, .return_type = .json } },/' \
  "$TEST_DEFAULT_CONFIG")
grep -q '\.collapse = true,' <<<"$TEST_KWM_CONFIG"
grep -q 'playsym-symbolic' <<<"$TEST_KWM_CONFIG"

# No host windows in this test (HW13): with tabs, the bar is as tall as a
# tab bar, 23 px (HW12); the measures of this test are below a bar of 20 px.
TEST_KWM_CONFIG=$(python3 - "$TEST_KWM_CONFIG" <<'PY'
import sys
text = sys.argv[1]
tabs = ".tabs = .{\n        .enabled = true,"
assert text.count(tabs) == 1
print(text.replace(tabs, tabs.replace("true", "false")), end="")
PY
)

# The settings portal of test-portal.py gives the GTK theme "Windows
# Standard" of win-classic-theme (the face #d4d0c8), and "Teal" (the face
# #c0c0c0) at SIGUSR1: the menu has the theme that kwm follows (TR8), also
# without the GSettings of a session.
export XDG_DATA_DIRS=$TEST_NOTIFY_THEMES${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}
before_river() {
  python3 "$TEST_PORTAL" "$work/portal.ready" win-classic-standard win-classic-teal 2>"$work/portal.log" &
  portal=$!
  pids+=("$portal")
  for _ in $(seq 50); do
    [ -s "$work/portal.ready" ] && return
    sleep 0.1
  done
  echo "kwm-test-tray: test-portal.py did not start" >&2
  exit 1
}

# shellcheck source=test-lib.sh
source "$TEST_LIB"

# count <png> <rrggbb> <x0> <y0> <x1> <y1>: the pixels of that color in the
# box.
count() {
  python3 - "$@" <<'PY'
import sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
color = tuple(int(sys.argv[2][i:i + 2], 16) for i in (0, 2, 4))
x0, y0, x1, y1 = (int(v) for v in sys.argv[3:7])
print(sum(
    1 for x in range(max(0, x0), min(img.width, x1)) for y in range(max(0, y0), min(img.height, y1))
    if img.getpixel((x, y)) == color
))
PY
}

# face <png> <x0> <y0> <x1> <y1>: the color of most pixels of the box that
# are not the color of the bar (#000000), as rrggbb.
face() {
  python3 - "$@" <<'PY'
import collections, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
x0, y0, x1, y1 = (int(v) for v in sys.argv[2:6])
count = collections.Counter(
    img.getpixel((x, y)) for x in range(max(0, x0), min(img.width, x1)) for y in range(max(0, y0), min(img.height, y1))
)
count.pop((0, 0, 0), None)
print("%02x%02x%02x" % count.most_common(1)[0][0] if count else "none")
PY
}

icons=$HOME/.local/share/icons/hicolor
mkdir -p "$icons/scalable/apps"
cat >"$icons/index.theme" <<'EOF'
[Icon Theme]
Name=Hicolor
Directories=scalable/apps

[scalable/apps]
Size=16
MinSize=1
MaxSize=512
Type=Scalable
EOF
square_svg() {
  printf '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16"><rect width="16" height="16" fill="#%s"/></svg>\n' "$1"
}
square_svg 000000 >"$icons/scalable/apps/netsym-symbolic.svg"
square_svg ff0000 >"$icons/scalable/apps/colorapp.svg"
square_svg 00ff00 >"$icons/scalable/apps/attn.svg"
square_svg 0000ff >"$icons/scalable/apps/blue.svg"
square_svg 000000 >"$icons/scalable/apps/playsym-symbolic.svg"

mkfifo "$work/tray"
: >"$work/menu-events"
python3 "$TEST_TRAY" "$work/tray" "$work/menu-events" netsym:netsym:Active colorapp:colorapp:Active:menu attn:attn:Active &
pids+=("$!")
exec {tray_fd}>"$work/tray"

start_input

# square <png> <rrggbb>: the left end of a square of 12 x 12 pixels of the
# color in the right part of the bar, or "none". Text has no such square.
square() {
  python3 - "$1" "$2" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
color = tuple(int(sys.argv[2][i:i + 2], 16) for i in (0, 2, 4))
pixels = image.load()
width = image.size[0]
for x in range(width // 2, width - 11):
    for y in range(0, 10):
        if all(pixels[x + dx, y + dy] == color for dx in range(12) for dy in range(12)):
            print(x)
            sys.exit()
print("none")
PY
}

# box <png> <rrggbb> <x>: "<width> <height> <2 * middle y>" of the pixels of
# the color from 4 pixels before <x> to 20 pixels after it, or "none". The
# text can have the color of a symbolic icon: it is not in this area.
box() {
  python3 - "$1" "$2" "$3" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
color = tuple(int(sys.argv[2][i:i + 2], 16) for i in (0, 2, 4))
start = int(sys.argv[3])
pixels = image.load()
width, height = image.size
points = [(x, y) for x in range(max(0, start - 4), min(width, start + 20)) for y in range(min(height, 40)) if pixels[x, y] == color]
if not points:
    print("none")
    sys.exit()
xs = [p[0] for p in points]
ys = [p[1] for p in points]
print(max(xs) - min(xs) + 1, max(ys) - min(ys) + 1, min(ys) + max(ys) + 1)
PY
}

# expect_tray <description> <symbolic> <red> <green>: each value is "yes" or
# "no": the bar shows that square, within 5 seconds.
expect_tray() {
  local got=""
  for _ in $(seq 25); do
    grim "$work/bar.png"
    local s r g
    s=$(square "$work/bar.png" a1a1a1)
    r=$(square "$work/bar.png" ff0000)
    g=$(square "$work/bar.png" 00ff00)
    got="symbolic $([ "$s" = none ] && echo no || echo yes) red $([ "$r" = none ] && echo no || echo yes) green $([ "$g" = none ] && echo no || echo yes)"
    if [ "$got" = "symbolic $2 red $3 green $4" ]; then
      echo "ok: $1"
      return
    fi
    sleep 0.2
  done
  echo "FAIL: $1 ($got)"
  failed=1
}

# expect_one <description>: the bar shows exactly one of the two colored
# squares, at the place of the symbolic item, within 5 seconds. A regular
# icon is 1 pixel larger on each side than the symbolic icon.
# shown_color is "red" or "green".
expect_one() {
  local r g
  for _ in $(seq 25); do
    grim "$work/bar.png"
    r=$(square "$work/bar.png" ff0000)
    g=$(square "$work/bar.png" 00ff00)
    if [ "$r" = "$((symbolic_x - 1))" ] && [ "$g" = none ]; then shown_color=red; echo "ok: $1"; return; fi
    if [ "$g" = "$((symbolic_x - 1))" ] && [ "$r" = none ]; then shown_color=green; echo "ok: $1"; return; fi
    sleep 0.2
  done
  echo "FAIL: $1 (red at $r, green at $g, not one of them at $((symbolic_x - 1)))"
  shown_color=none
  failed=1
}

expect_tray "collapsed, the bar shows only the symbolic item" yes no no
# The icon of the script widget at the right end moves the tray: wait for
# it before the place of the symbolic item.
for _ in $(seq 50); do
  grim "$work/bar.png"
  [ "$(square "$work/bar.png" f29718)" != none ] && break
  sleep 0.1
done
symbolic_x=$(square "$work/bar.png" a1a1a1)

input move $((symbolic_x + 6)) 8
expect_tray "the pointer on the tray shows all items" yes yes yes
grim "$work/bar.png"
if [ "$(square "$work/bar.png" a1a1a1)" = "$symbolic_x" ]; then
  echo "ok: the symbolic item stays under the pointer"
else
  echo "FAIL: the symbolic item stays under the pointer (at $(square "$work/bar.png" a1a1a1), not $symbolic_x)"
  failed=1
fi

# A regular icon is 16 pixels and a symbolic icon is 14 pixels (scale 1),
# on the same middle line.
symbolic_box=$(box "$work/bar.png" a1a1a1 "$symbolic_x")
red_box=$(box "$work/bar.png" ff0000 "$(square "$work/bar.png" ff0000)")
read -r _ _ symbolic_middle <<<"$symbolic_box"
read -r _ _ red_middle <<<"$red_box"
if [ "${symbolic_box% *}" = "14 14" ] && [ "${red_box% *}" = "16 16" ] && [ "$symbolic_middle" = "$red_middle" ]; then
  echo "ok: the symbolic icon is 2 pixels smaller, on the same middle line"
else
  echo "FAIL: the symbolic icon is 2 pixels smaller, on the same middle line (symbolic: $symbolic_box, regular: $red_box)"
  failed=1
fi

# The script widget at the right of the clock: its symbolic icon has the
# accent color (#f29718), the size of a symbolic tray icon and the middle
# line of the tray icons, and nothing is at its right. The bar is 20
# pixels high; the border of a focused window has the same color, below it.
read -r ax0 ay0 ax1 ay1 clock_x1 <<<"$(python3 - "$work/bar.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
pixels = image.load()
width = image.size[0]
accent = [(x, y) for y in range(20) for x in range(width // 2, width) if pixels[x, y] == (0xf2, 0x97, 0x18)]
if not accent:
    print("none none none none none")
    sys.exit()
x0 = min(p[0] for p in accent)
text = [x for y in range(20) for x in range(x0 - 80, x0) if pixels[x, y] == (0xa1, 0xa1, 0xa1)]
print(x0, min(p[1] for p in accent), max(p[0] for p in accent), max(p[1] for p in accent), max(text) if text else "none")
PY
)"
if [ "$ax0" != none ] && [ $((ax1 - ax0 + 1)) = 14 ] && [ $((ay1 - ay0 + 1)) = 14 ] \
  && [ $((ay0 + ay1 + 1)) = "$red_middle" ] && [ "$clock_x1" != none ] && [ "$clock_x1" -lt "$ax0" ] \
  && [ $((ax1)) -ge $((1280 - 12)) ]; then
  echo "ok: the icon of the script widget is at the right of the clock, 14 pixels, in the accent color"
else
  echo "FAIL: the icon of the script widget (accent box $ax0 $ay0 $ax1 $ay1, clock ends at $clock_x1, middle of the tray icons $red_middle)"
  failed=1
fi

input move 640 400
expect_tray "the pointer away from the tray hides the items again" yes no no

echo "status attn NeedsAttention" >&"$tray_fd"
expect_tray "an item that needs attention shows while the tray is collapsed" yes no yes
echo "status attn Active" >&"$tray_fd"
expect_tray "after the attention, the item hides again" yes no no

# Without a symbolic item and without an item that needs attention, the bar
# shows the last item, in the place of the symbolic item, so the pointer has
# an item to go to.
echo "remove netsym" >&"$tray_fd"
expect_one "without a symbolic item, the bar shows only the last item"
last=$shown_color
input move $((symbolic_x + 6)) 8
expect_tray "the pointer on the last item shows all items" no yes yes
input move 640 400
expect_one "away from the tray, only the last item again"
if [ "$shown_color" = "$last" ]; then
  echo "ok: the same item stays the last item"
else
  echo "FAIL: the same item stays the last item ($shown_color, not $last)"
  failed=1
fi
# An item that needs attention is an item to go to: the tray collapses to it.
echo "status attn NeedsAttention" >&"$tray_fd"
expect_tray "with an item that needs attention, the tray shows only that item" no no yes
echo "status attn Active" >&"$tray_fd"
expect_one "after the attention, only the last item again"

# An item that needs attention, with a hidden item after it in the order
# (the items of the test have one program name, thus the order is by id:
# zz, colorapp, attn). The pointer on its icon shows all items, and the
# icon stays under the pointer: else a click goes to another item. The
# items that stay come at the right end of the order (shown_before).
echo "add sym2:netsym:Active" >&"$tray_fd"
echo "add zz:blue:NeedsAttention" >&"$tray_fd"
for _ in $(seq 25); do
  grim "$work/bar.png"
  blue_x=$(square "$work/bar.png" 0000ff)
  [ "$blue_x" != none ] && [ "$(square "$work/bar.png" ff0000)" = none ] && break
  sleep 0.2
done
input move $((blue_x + 6)) 8
expect_tray "the pointer on the item that needs attention shows all items" yes yes yes
grim "$work/bar.png"
if [ "$(square "$work/bar.png" 0000ff)" = "$blue_x" ]; then
  echo "ok: the item that needs attention stays under the pointer"
else
  echo "FAIL: the item that needs attention stays under the pointer (at $(square "$work/bar.png" 0000ff), not $blue_x)"
  failed=1
fi
input move 640 400

# The menu of an item (TR8). The red item has the dbusmenu of test-tray.py.
# The pointer on the tray shows all items; a right click on the red icon
# opens the menu: a layer surface of GTK below the bar, at the icon.

# changed <before.png> <after.png> <x0> <y0> <x1> <y1>: the number of
# pixels of the box that differ between the two images.
changed() {
  python3 - "$@" <<'PY'
import sys
from PIL import Image, ImageChops
before = Image.open(sys.argv[1]).convert("RGB")
after = Image.open(sys.argv[2]).convert("RGB")
box = tuple(int(v) for v in sys.argv[3:7])
diff = ImageChops.difference(before.crop(box), after.crop(box)).convert("L")
print(sum(1 for p in diff.getdata() if p))
PY
}

# expect_log <regex> <description>: the log of kwm has a line that matches
# the extended regex, within 5 seconds.
expect_log() {
  for _ in $(seq 50); do
    if grep -qE "$1" "$work/river.log"; then
      echo "ok: $2"
      return
    fi
    sleep 0.1
  done
  echo "FAIL: $2 (no line matches $1)"
  failed=1
}

# expect_event <line> <description>: the events file of the dbusmenu has
# the line, within 5 seconds.
expect_event() {
  for _ in $(seq 50); do
    if grep -qxF "$1" "$work/menu-events"; then
      echo "ok: $2"
      return
    fi
    sleep 0.1
  done
  echo "FAIL: $2 (events: $(tr '\n' ';' <"$work/menu-events"))"
  failed=1
}

input move $((blue_x + 6)) 8
expect_tray "the pointer on the tray shows all items, for the menu" yes yes yes
grim "$work/before.png"
red_x=$(square "$work/before.png" ff0000)
if [ "$red_x" = none ]; then
  echo "FAIL: the red item for the menu"
  failed=1
else
  # The box below the bar where the menu shows: the menu ends at the right
  # edge of the icon, because the icon is near the right edge of the output.
  # The box starts below the row of the tooltip of the item under the
  # pointer (18 pixels below the bar): the tooltip comes and goes with the
  # hover, also while the menu shows.
  box=($((red_x - 400)) 40 $((red_x + 40)) 300)
  input move $((red_x + 6)) 8
  input press right
  input release right
  expect_log "the menu shows: kwm-menu" "a right click on the item shows its menu with the rows of the dbusmenu"
  sleep 0.5
  grim "$work/menu.png"
  n=$(changed "$work/before.png" "$work/menu.png" "${box[@]}")
  if [ "$n" -gt 200 ]; then
    echo "ok: the menu draws below the bar at the item ($n pixels)"
  else
    echo "FAIL: the menu draws below the bar at the item ($n pixels changed)"
    failed=1
  fi
  if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then cp "$work/menu.png" "$TEST_SCREENSHOT_DIR/tray-menu.png"; fi
  menu_face=$(face "$work/menu.png" "${box[@]}")
  if [ "$menu_face" = d4d0c8 ]; then
    echo "ok: the menu has the face of the GTK theme of the portal, Windows Standard (TR8)"
  else
    echo "FAIL: the menu has the face of the GTK theme of the portal (#$menu_face for #d4d0c8; TR8)"
    failed=1
  fi
  # The items are the items of a GTK menu of the theme (TR8): no item has
  # the selection color when the menu opens; the pointer on an item (the
  # second one, "Checked") gives it the selection color of Windows Standard
  # (#0a246a) over the width of the menu.
  selected=$(count "$work/menu.png" 0a246a "${box[@]}")
  if [ "$selected" -eq 0 ]; then
    echo "ok: no item has the selection color when the menu opens"
  else
    echo "FAIL: an item has the selection color when the menu opens ($selected pixels)"
    failed=1
  fi
  # A pointer moves in steps: GTK 3 ignores the enter of a menu until a
  # motion in it (the menu came without a click in it), and it keeps a
  # motion that crosses from one item to the next until the next event.
  input move $((red_x - 20)) 46
  input move $((red_x - 20)) 55
  input move $((red_x - 20)) 56
  sleep 0.5
  grim "$work/menu-hover.png"
  if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then cp "$work/menu-hover.png" "$TEST_SCREENSHOT_DIR/tray-menu-hover.png"; fi
  selected=$(count "$work/menu-hover.png" 0a246a "${box[@]}")
  if [ "$selected" -gt 1000 ]; then
    echo "ok: the item under the pointer has the selection color of the theme ($selected pixels; TR8)"
  else
    echo "FAIL: the item under the pointer has the selection color of the theme ($selected pixels; TR8)"
    failed=1
  fi
  # The submenu "More" is a submenu of the GTK menu: the pointer on its item
  # opens it beside the menu, a second panel in the face color.
  face_before=$(count "$work/menu-hover.png" d4d0c8 0 20 1280 400)
  input move $((red_x - 20)) 86
  input move $((red_x - 20)) 87
  input move $((red_x - 20)) 88
  sleep 0.8
  grim "$work/menu-submenu.png"
  if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then cp "$work/menu-submenu.png" "$TEST_SCREENSHOT_DIR/tray-menu-submenu.png"; fi
  face_after=$(count "$work/menu-submenu.png" d4d0c8 0 20 1280 400)
  if [ "$face_after" -gt $((face_before + 1000)) ]; then
    echo "ok: the pointer on the item of a submenu opens the submenu beside the menu ($face_before, then $face_after pixels of the face)"
  else
    echo "FAIL: the pointer on the item of a submenu opens the submenu beside the menu ($face_before, then $face_after pixels of the face)"
    failed=1
  fi
  # Back on the tray: the pointer left it, and the tray collapses without
  # it; the pointer on the blue item gives the state of before.png.
  input move $((blue_x + 6)) 8

  # Escape closes the submenu, a second Escape the menu, without a choice:
  # the item gets "closed".
  input key 1 down
  input key 1 up
  sleep 0.2
  input key 1 down
  input key 1 up
  expect_event "menu closed 0" "Escape closes the menu, and the item gets the event closed"
  expect_log "the menu closed" "kwm forgets the menu"
  sleep 0.3
  grim "$work/after.png"
  n=$(changed "$work/before.png" "$work/after.png" "${box[@]}")
  if [ "$n" -lt 50 ]; then
    echo "ok: the menu is gone ($n pixels differ)"
  else
    echo "FAIL: the menu is gone ($n pixels differ)"
    failed=1
  fi

  # The menu again, after a change of the GTK theme to Teal: the menu has
  # the new theme (TR8). The first row has the keyboard focus, Return
  # chooses it, and the item gets "clicked" for Open (id 1), then "closed".
  kill -USR1 "$portal"
  expect_log "GTK theme win-classic-teal: " "kwm follows the new theme of the portal"
  : >"$work/menu-events"
  input move $((red_x + 6)) 8
  input press right
  input release right
  for _ in $(seq 50); do
    [ "$(grep -c "the menu shows: kwm-menu" "$work/river.log")" -ge 2 ] && break
    sleep 0.1
  done
  if [ "$(grep -c "the menu shows: kwm-menu" "$work/river.log")" -ge 2 ]; then
    echo "ok: a second right click shows the menu again"
  else
    echo "FAIL: a second right click shows the menu again"
    failed=1
  fi
  sleep 0.5
  grim "$work/menu-teal.png"
  menu_face=$(face "$work/menu-teal.png" "${box[@]}")
  if [ "$menu_face" = c0c0c0 ]; then
    echo "ok: the menu has the face of the new theme, Teal (TR8)"
  else
    echo "FAIL: the menu has the face of the new theme (#$menu_face for #c0c0c0; TR8)"
    failed=1
  fi
  # The keyboard of a GTK menu: Down selects the first item, Return
  # chooses it.
  input key 108 down
  input key 108 up
  input key 28 down
  input key 28 up
  expect_event "menu clicked 1" "Down and Return choose the first item: the item gets clicked for it"
  expect_event "menu closed 0" "and the menu closes"
fi
input move 640 400

if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/river.log" "$TEST_SCREENSHOT_DIR/river.log"
fi
if [ "$failed" -ne 0 ]; then
  echo "kwm-test-tray: the log of kwm:" >&2
  grep -E "tray|icons|menu|gtk|Gtk|Gdk|GLib" "$work/river.log" | tail -60 >&2 || true
  exit 1
fi
echo "kwm-test-tray: all tests passed"
