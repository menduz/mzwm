# Tests the notifications of kwm: the server on the session bus, the
# drawing, the pointer, the pause, the history and the control methods. Run
# it with the environment of `kwm-test-notify` in tests.nix. Refer to
# src/wm/notify.zig and doc/dunst.md.
#
# test-notify.py is the client. The output is 1280x720 and the bar is 20
# pixels high (config.def.zon without the host windows, below): a notification
# is 420 pixels wide, 4 pixels from the right edge (x 856 to 1275), and the
# first one starts at y 24. The GTK theme is the scheme "Windows Standard" of
# win-classic-theme (win-classic-standard): a notification has the colors of a
# window of the theme. The body has the window color #d4d0c8, with black text
# (notify_colors.contrast). The frame of a palette window is 2 pixels, the two
# raised edges of a window border: face #d4d0c8, highlight #ffffff, shadow
# #808080 and frame #404040; the close button, the buttons of the actions and
# the progress bar have the same colors. The title row is the title bar of the
# theme: a gradient from #0a246a at the left to #a6caf0 at the right, the name
# of the program in white, the glyph of the close button in black. The timeout
# bar is the 3 last rows inside the frame, in the text color. A critical
# notification flashes between #ff3333 (bar.widget_colors) and the window
# color.
#
# The menu of the actions is the menu window of kwm (TR8, a GTK window at
# the notification): the test chooses the second row with the keyboard.
#
# Usage: kwm-test-notify
#
# With TEST_SCREENSHOT_DIR, the test writes notify-*.png there.
set -euo pipefail

TEST_NAME=notify

# No host windows in this test (HW13): with tabs, the bar is as tall as a
# tab bar, 23 px (HW12), and the first notification starts below it; this
# test is about the notifications, below the bar of 20 px of config.def.zon.
TEST_KWM_CONFIG=$(python3 - "$TEST_DEFAULT_CONFIG" <<'PY'
import sys
text = open(sys.argv[1]).read()
tabs = ".tabs = .{\n        .enabled = true,"
assert text.count(tabs) == 1
print(text.replace(tabs, tabs.replace("true", "false")), end="")
PY
)

# Two schemes of win-classic-theme: "Windows Standard" and "Teal". The
# settings portal gives the first, and the second at SIGUSR1.
export XDG_DATA_DIRS=$TEST_NOTIFY_THEMES

# xdg-open writes the URL that it gets, for the URLs of the notifications.
fakebin=$(mktemp -d)
printf '#!%s\necho "$1" >>"%s/opened"\n' "$(command -v bash)" "$fakebin" >"$fakebin/xdg-open"
chmod +x "$fakebin/xdg-open"
export PATH=$fakebin:$PATH

before_river() {
  python3 "$TEST_PORTAL" "$work/portal.ready" win-classic-standard win-classic-teal 2>"$work/portal.log" &
  portal=$!
  pids+=("$portal")
  for _ in $(seq 50); do
    [ -s "$work/portal.ready" ] && return
    sleep 0.1
  done
  echo "kwm-test-notify: test-portal.py did not start" >&2
  exit 1
}

# shellcheck source=test-lib.sh
source "$TEST_LIB"

start_input

mkfifo "$work/notify"
: >"$work/results"
python3 "$TEST_NOTIFY" "$work/notify" "$work/results" &
pids+=("$!")
exec {notify_fd}>"$work/notify"

# expect_line <regex> <description> [seconds]: a line of the results
# matches the extended regex.
expect_line() {
  for _ in $(seq $((${3:-5} * 10))); do
    if grep -qE "$1" "$work/results"; then
      echo "ok: $2"
      return
    fi
    sleep 0.1
  done
  echo "FAIL: $2 (no line /$1/)"
  failed=1
}

# no_line <regex> <description> <seconds>: no line matches for that long.
no_line() {
  sleep "$3"
  if grep -qE "$1" "$work/results"; then
    echo "FAIL: $2 ($(grep -E "$1" "$work/results" | head -1))"
    failed=1
  else
    echo "ok: $2"
  fi
}

# send <command>: a command to test-notify.py; wait until it is done. The
# count of "done" lines is read before the command, not kept in a variable:
# `count` calls send in a subshell, which cannot change a variable of the
# shell.
send() {
  local before
  before=$(grep -c '^done$' "$work/results" || true)
  echo "$*" >&"$notify_fd"
  for _ in $(seq 100); do
    [ "$(grep -c '^done$' "$work/results" || true)" -gt "$before" ] && return
    sleep 0.1
  done
  echo "kwm-test-notify: test-notify.py did not do: $*" >&2
  exit 1
}

# id <tag>: the ID of the notification of that tag.
id() {
  sed -n "s/^id $1 //p" "$work/results" | tail -1
}

# reply <tag>: the JSON reply of that tag.
reply() {
  sed -n "s/^reply $1 //p" "$work/results" | tail -1
}

# count <tag> <property>: the value of a count property.
count() {
  send get "$1" "$2"
  reply "$1"
}

# shot <name>: a screenshot, after the next render.
shot() {
  sleep 0.6
  grim "$work/$1.png"
  if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
    cp "$work/$1.png" "$TEST_SCREENSHOT_DIR/notify-$1.png"
  fi
}

# boxes <png>: one line "top bottom body frame" for each notification at
# the right of the output, from the top: the rows of the left column (x 856)
# that are not the color at its left, the color of the body at the bottom
# left (above the timeout bar), and the frame color of the bottom edge.
boxes() {
  python3 - "$1" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
width, height = image.size
left = width - 4 - 420
def hexc(c):
    return "%02x%02x%02x" % c
# Below the bar (20 pixels): its text is not a notification.
y = 20
while y < height:
    if px[left, y] == px[left - 1, y]:
        y += 1
        continue
    top = y
    while y < height and px[left, y] != px[left - 1, y]:
        y += 1
    print(top, y, hexc(px[left + 5, y - 6]), hexc(px[left + 2, y - 1]))
PY
}

# pixel <png> <x> <y>: the color of a pixel, rrggbb.
pixel() {
  python3 - "$@" <<'PY'
import sys
from PIL import Image
c = Image.open(sys.argv[1]).convert("RGB").getpixel((int(sys.argv[2]), int(sys.argv[3])))
print("%02x%02x%02x" % c)
PY
}

expect_line '^ready$' "the client is on the bus"

# The server.
send info
expect_line '^info kwm menduz ' "GetServerInformation gives kwm"
send caps
expect_line '^caps .*actions.*body-markup.*persistence.*x-dunst-stack-tag' "GetCapabilities gives the capabilities of dunst and persistence"

# A notification and its look.
send notify first Hello body=A\\sbody timeout=2500
[ "$(id first)" = 1 ] && echo "ok: the first ID is 1" || { echo "FAIL: the first ID is $(id first)"; failed=1; }
shot one
read -r top bottom body border <<<"$(boxes "$work/one.png" | head -1)"
[ "$top" = 24 ] && echo "ok: the notification is below the bar ($top)" || { echo "FAIL: the notification starts at y $top"; failed=1; }
[ "$body" = d4d0c8 ] && echo "ok: the body has the window color of the theme" || { echo "FAIL: the body is $body"; failed=1; }
# bezel <png> <top> <bottom>: "FACE HIGHLIGHT SHADOW FRAME" of the close
# button (x 1260 to 1271, from its top row: 11 pixels of one color, not the
# gradient of the title row), then the same of the frame at x 1000 (face
# and highlight at the top, shadow and frame at the bottom).
bezel() {
  python3 - "$1" "$2" "$3" <<'PY'
import sys
from PIL import Image
px = Image.open(sys.argv[1]).convert("RGB").load()
top, bottom = int(sys.argv[2]), int(sys.argv[3])
def hexc(c):
    return "%02x%02x%02x" % c
y = next(y for y in range(top + 2, top + 30) if len({px[x, y] for x in range(1260, 1271)}) == 1)
button = [px[1261, y + 1], px[1260, y], px[1270, y + 8], px[1271, y + 9]]
frame = [px[1000, top], px[1000, top + 1], px[1000, bottom - 2], px[1000, bottom - 1]]
print(" ".join(map(hexc, button)), "/", " ".join(map(hexc, frame)))
PY
}
# countdown <png> <bottom>: "LEFT WENT" of the timeout bar, the 3 last rows
# inside the frame (x 858 to 1273, 416 pixels): the pixels in the text
# color (black) from the left, then the pixels of the body. "none": no bar.
countdown() {
  python3 - "$1" "$2" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
bottom = int(sys.argv[2])
black = (0, 0, 0)
rows = [bottom - 5, bottom - 4, bottom - 3]
x = 858
while x < 1274 and all(px[x, y] == black for y in rows):
    x += 1
left = x - 858
went = sum(1 for x in range(858 + left, 1274) if all(px[x, y] != black for y in rows))
print(left, went) if left + went == 416 else print("none")
PY
}
# The timeout: NotificationClosed(1, expired) after 2.5 s, not before.
no_line '^closed 1 ' "no NotificationClosed before the timeout" 1.5
expect_line '^closed 1 1$' "NotificationClosed(1, 1) after the timeout" 3

# The timeout bar: the notification shows for 2.5 s, the screenshot is
# from after about 0.6 s: a part of the bar went, the rest stays.
read -r left went <<<"$(countdown "$work/one.png" "$bottom")"
[ "$went" != "" ] && [ $((left + went)) = 416 ] && [ "$left" -gt 200 ] && [ "$left" -lt 400 ] \
  && echo "ok: the timeout bar at the bottom ($left of 416 stay)" || { echo "FAIL: the timeout bar: $left $went"; failed=1; }

# The frame and the close button in the window colors of the theme: the
# outer edge (face at the top, frame at the bottom), the inner edge
# (highlight at the top, shadow at the bottom).
colors=$(bezel "$work/one.png" "$top" "$bottom")
[ "$colors" = "d4d0c8 ffffff 808080 404040 / d4d0c8 ffffff 808080 404040" ] && [ "$border" = 404040 ] \
  && echo "ok: the frame and the close button have the window colors of the theme ($colors)" || { echo "FAIL: the frame and the close button: $colors"; failed=1; }
# The title row is the title bar of the theme, inside the 2 pixels of the
# frame: the gradient from the left end to the right end. At x 1270 the
# timeout bar went: the last row of the body shows the window color.
caption="$(pixel "$work/one.png" 858 $((top + 2))) $(pixel "$work/one.png" 1273 $((top + 2)))"
[ "$caption" = "0a246a a6caf0" ] && echo "ok: the title row is the gradient of the title bar ($caption)" || { echo "FAIL: the title row: $caption"; failed=1; }
[ "$(pixel "$work/one.png" 1270 $((bottom - 3)))" = d4d0c8 ] && echo "ok: the body has one color" || { echo "FAIL: the bottom of the body: $(pixel "$work/one.png" 1270 $((bottom - 3)))"; failed=1; }
# text_in_caption <png> <top> <rrggbb>: the pixels of that color in the
# title row, left of the close button.
text_in_caption() {
  python3 - "$1" "$2" "$3" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
top = int(sys.argv[2])
color = tuple(int(sys.argv[3][i:i + 2], 16) for i in (0, 2, 4))
print(sum(1 for x in range(859, 1240) for y in range(top + 3, top + 15) if px[x, y] == color))
PY
}
[ "$(text_in_caption "$work/one.png" "$top" ffffff)" -ge 20 ] && echo "ok: the title row shows the name of the program" || { echo "FAIL: no name in the title row"; failed=1; }
[ "$(pixel "$work/one.png" 1276 40)" != "$border" ] && [ "$(pixel "$work/one.png" 1275 40)" = "$border" ] \
  && echo "ok: the notification is 4 pixels from the right edge" || { echo "FAIL: the right edge"; failed=1; }

# A critical notification shows first and flashes: some screenshots show it
# in the alert color, others in the gradient. A client color (the title
# color of "Teal") wins over the default.
send notify low Updates urgency=0 'body=3\supdates\sare\savailable'
send notify crit 'Battery\slow' urgency=2 'body=10%\sleft.<br>Connect\sthe\scharger.'
send notify hint 'Build\sfinished' bgcolor=#008080 frcolor=#a6caf0 'body=kwm\sbuilt\sin\s42\ss.'
shot colors
mapfile -t rows < <(boxes "$work/colors.png")
[ "${#rows[@]}" -ge 3 ] && echo "ok: three notifications show" || { echo "FAIL: ${#rows[@]} notifications show"; failed=1; }
phases=$(for i in $(seq 12); do grim "$work/blink-$i.png"; boxes "$work/blink-$i.png" | head -1 | cut -d' ' -f3-; sleep 0.07; done | sort -u)
# In the alert phase the frame keeps the colors of the theme: its frame
# color is #404040.
phases=$(cut -d' ' -f1 <<<"$phases" | sort -u | tr '\n' ,)/$(grep '^ff3333 ' <<<"$phases" | cut -d' ' -f2 || true)
[ "$phases" = "d4d0c8,ff3333,/404040" ] && echo "ok: the critical one is first and flashes in the alert color" || { echo "FAIL: the colors of the first one: $phases"; failed=1; }
# After the pointer was on it once, it does not flash again: the window
# color.
input move 1000 40
sleep 0.3
input move 400 400
phases=$(for i in $(seq 12); do grim "$work/seen-$i.png"; boxes "$work/seen-$i.png" | head -1 | cut -d' ' -f3; sleep 0.07; done | sort -u | tr '\n' ,)
[ "$phases" = "d4d0c8," ] && echo "ok: after the pointer, the critical one stops to flash" || { echo "FAIL: the colors after the pointer: $phases"; failed=1; }
# frcolor is a hint of dunst that kwm does not take: the body has the
# color of the client, the frame keeps the colors of the theme.
printf '%s\n' "${rows[@]}" | grep -q ' 008080 404040$' && echo "ok: the color of the client, without frcolor" || { echo "FAIL: no box with the color of the client"; failed=1; }

# A replace keeps the ID and sends no NotificationClosed.
send notify low2 Low2 urgency=0 replaces="$(id low)"
[ "$(id low2)" = "$(id low)" ] && echo "ok: a replace keeps the ID" || { echo "FAIL: the replace gave $(id low2)"; failed=1; }
no_line "^closed $(id low) " "no NotificationClosed for a replace" 0.5

# D-1: an unknown replaces_id is its ID, and the next new ID is after it.
send notify unknown Unknown replaces=50
send notify after After
[ "$(id unknown) $(id after)" = "50 51" ] && echo "ok: an unknown replaces_id moves the counter (50 51)" || { echo "FAIL: the IDs are $(id unknown) $(id after)"; failed=1; }

# A stack tag replaces the notification of the same app.
send notify vol1 Volume\\s10 stack=volume value=10
send notify vol2 Volume\\s20 stack=volume value=20
expect_line "^closed $(id vol1) 1$" "a stack tag closes the old notification as expired"

send call close-all CloseAll
expect_line "^closed $(id crit) 2$" "CloseAll closes the critical one, dismissed"
expect_line "^closed $(id vol2) 2$" "CloseAll closes the volume one, dismissed"
[ "$(count displayed Displayed)" = 0 ] && echo "ok: nothing is displayed after CloseAll" || { echo "FAIL: $(reply displayed) displayed"; failed=1; }

# The pointer: a right click closes it; the left click runs the default
# action, then closes it.
send notify right Right\\sclick
sleep 0.6
input move 1000 40
input press right
input release right
input move 400 400
expect_line "^closed $(id right) 2$" "a right click closes the notification"

send notify left Left\\sclick actions=default,Open
sleep 0.6
input move 1000 40
input press
input release
input move 400 400
expect_line "^action $(id left) default$" "a left click invokes the default action"
expect_line "^closed $(id left) 2$" "and then closes the notification"

# The buttons: each action but "default" has a button, in the bottom right
# corner, as a dialog. The button at the right is "No": 75 pixels wide, its
# right edge 14 pixels in from the right edge of the notification (the
# frame and the padding), its bottom 17 pixels in from the bottom (and the
# timeout bar). A button has the window colors of the theme: highlight
# #ffffff, shadow #808080 and frame #404040.
send notify buttons Buttons actions=default,Open,yes,Yes,no,No
shot buttons
read -r top bottom _ _ <<<"$(boxes "$work/buttons.png" | head -1)"
low=$((bottom - 18))
[ "$(pixel "$work/buttons.png" 1261 "$low") $(pixel "$work/buttons.png" 1260 $((low - 1))) $(pixel "$work/buttons.png" 1187 $((low - 5)))" = "404040 808080 ffffff" ] \
  && echo "ok: a raised button in the bottom right corner" \
  || { echo "FAIL: the button: $(pixel "$work/buttons.png" 1261 "$low") $(pixel "$work/buttons.png" 1260 $((low - 1))) $(pixel "$work/buttons.png" 1187 $((low - 5)))"; failed=1; }
input move 1225 $((low - 8))
input press
shot buttons-down
[ "$(pixel "$work/buttons-down.png" 1187 $((low - 5)))" = 404040 ] && echo "ok: a pressed button is sunken" || { echo "FAIL: the pressed button: $(pixel "$work/buttons-down.png" 1187 $((low - 5)))"; failed=1; }
input move 400 400
input release
no_line "^action $(id buttons) " "a release away from the button does nothing" 1
input move 1225 $((low - 8))
input press
input release
input move 400 400
expect_line "^action $(id buttons) no$" "a click on a button invokes its action"
expect_line "^closed $(id buttons) 2$" "and then closes the notification"

# The close button of the title bar: 12 x 10 pixels, 2 pixels from the right
# end of the title bar (x 1260 to 1271), the glyph in black (buttons_color). A click closes
# the notification, dismissed, and invokes no action (also not "default").
send notify closable Closable actions=default,Open timeout=0
shot closable
read -r top _ _ _ <<<"$(boxes "$work/closable.png" | head -1)"
glyph=$(python3 - "$work/closable.png" "$top" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
top = int(sys.argv[2])
print(sum(1 for x in range(1260, 1272) for y in range(top + 2, top + 24) if px[x, y] == (0, 0, 0)))
PY
)
[ "$glyph" = 18 ] && echo "ok: the close button shows its glyph" || { echo "FAIL: $glyph pixels of the glyph of the close button"; failed=1; }
input move 1263 $((top + 10))
input press
input release
input move 400 400
expect_line "^closed $(id closable) 2$" "the close button closes the notification"
no_line "^action $(id closable) " "the close button invokes no action" 0.5

# With buttons, the body has only the action "default": without it, a
# click on the body closes the notification and invokes nothing.
send notify single Single actions=only,Only
sleep 0.6
input move 1000 40
input press
input release
input move 400 400
expect_line "^closed $(id single) 2$" "a click on the body of a notification with buttons closes it"
no_line "^action $(id single) " "and invokes no action" 0.5

# The control method Action of a notification with two actions shows the
# menu of the actions: a native GTK menu with one item per action (TR8).
# No item is selected; Down selects the first, Down again the second, and
# Return chooses it.
send notify menu Menu actions=one,First,two,Second
sleep 0.6
send call action0 Action u:0
for _ in $(seq 50); do
  grep -q "the menu Menu shows: 2 rows" "$work/river.log" && break
  sleep 0.1
done
if grep -q "the menu Menu shows: 2 rows" "$work/river.log"; then
  echo "ok: the menu shows the two actions"
else
  echo "FAIL: the menu shows the two actions ($(grep -c "the menu" "$work/river.log") menu lines)"
  failed=1
fi
sleep 0.5
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then grim "$TEST_SCREENSHOT_DIR/notify-menu.png"; fi
input key 108 down
input key 108 up
input key 108 down
input key 108 up
input key 28 down
input key 28 up
expect_line "^action $(id menu) two$" "the menu of the actions invokes the chosen action"
send close "$(id menu)"
expect_line "^closed $(id menu) 3$" "CloseNotification closes it"

# The pointer on a notification halts the timeouts of all notifications;
# when it leaves, each one continues with the time that stayed.
send notify hover Hover timeout=1500
send notify hover-other Other timeout=1500
sleep 0.6
# On the title row: the cursor in the screenshot must not cover the bar.
input move 1150 30
shot hover
sleep 0.5
shot hover-later
mapfile -t hover_rows < <(boxes "$work/hover.png")
read -r _ bottom1 _ _ <<<"${hover_rows[0]}"
read -r _ bottom2 _ _ <<<"${hover_rows[1]:-0 0 0 0}"
lines="$(countdown "$work/hover.png" "$bottom1"),$(countdown "$work/hover.png" "$bottom2")"
later="$(countdown "$work/hover-later.png" "$bottom1"),$(countdown "$work/hover-later.png" "$bottom2")"
read -r left1 _ <<<"${lines%%,*}"
read -r left2 _ <<<"${lines##*,}"
[ "$lines" = "$later" ] && [ "${left1:-0}" -gt 0 ] && [ "${left1:-416}" -lt 416 ] && [ "${left2:-0}" -gt 0 ] && [ "${left2:-416}" -lt 416 ] \
  && echo "ok: the timeout bars of the two notifications halt below the pointer ($lines)" || { echo "FAIL: the timeout bars below the pointer: $lines, then $later"; failed=1; }
no_line "^closed ($(id hover)|$(id hover-other)) " "no expiry of the two while the pointer is on one" 2.4
input move 400 400
# About 0.8 s of the 1.5 s stays: no expiry at once.
no_line "^closed ($(id hover)|$(id hover-other)) " "the timeouts continue with the time that stayed" 0.3
expect_line "^closed $(id hover) 1$" "it expires after the pointer leaves" 4
expect_line "^closed $(id hover-other) 1$" "and the other one too" 4

# A replace (for example a new progress) while the pointer is on the
# notification: the pointer is still on it, no expiry.
send notify hover-replaced Hover timeout=1500
sleep 0.6
input move 1000 40
sleep 0.3
send notify hover-replaced2 Hover\\s2 replaces="$(id hover-replaced)" timeout=1500
no_line "^closed $(id hover-replaced) " "no expiry after a replace while the pointer is on the notification" 3
input move 400 400
expect_line "^closed $(id hover-replaced) 1$" "it expires after the pointer leaves" 4

# A notification that shows below the pointer, and the pointer does not move.
input move 1000 40
sleep 0.3
send notify hover-still Still timeout=1500
no_line "^closed $(id hover-still) " "no expiry for a notification that shows below the pointer" 3
input move 400 400
expect_line "^closed $(id hover-still) 1$" "it expires after the pointer leaves" 4

# The pause: the notifications wait; the sound plays once.
send set-paused true
send notify paused Paused
[ "$(count displayed Displayed) $(count waiting Waiting)" = "0 1" ] && echo "ok: a paused notification waits" || { echo "FAIL: $(reply displayed) displayed, $(reply waiting) waiting"; failed=1; }
send set-paused false
sleep 0.5
[ "$(count displayed Displayed)" = 1 ] && echo "ok: it shows after the pause" || { echo "FAIL: $(reply displayed) displayed after the pause"; failed=1; }
send set-paused true
send set-paused false
sleep 0.5
sounds=$(grep -c "sound of notification $(id paused)\$" "$work/river.log" || true)
[ "$sounds" = 1 ] && echo "ok: the sound plays once, also after a second pause (D-4)" || { echo "FAIL: the sound played $sounds times"; failed=1; }

# The control methods. Action checks the displayed list (D-7).
send notify act Act actions=default,Go
# "Paused" has the lower ID: it is first, and "Act" is at the position 1.
send call action1 Action u:1
expect_line "^action $(id act) default$" "Action(1) invokes the action of the second notification"
send call action5 Action u:5
expect_line '^error action5 org.freedesktop.DBus.Error.InvalidArgs$' "Action(5) is an error with two notifications"
send close "$(id act)"
expect_line "^closed $(id act) 3$" "CloseNotification closes with the reason 3"
send call top CloseTop
expect_line "^closed $(id paused) 2$" "CloseTop closes the first notification"

# The history: the newest first; a notification shown again does not
# expire and sends no NotificationClosed when it closes again.
send call history History
history=$(reply history)
python3 - "$history" "$(id paused)" "$(id act)" <<'PY' && echo "ok: History gives the newest first" || { echo "FAIL: History: $history"; failed=1; }
import json, sys
h = json.loads(sys.argv[1])[0]
assert h[0]["id"] == int(sys.argv[2]) and h[0]["summary"] == "Paused", h[0]
assert h[1]["id"] == int(sys.argv[3]), h[1]
assert h[0]["sandbox"] == "" and h[0]["timestamp"] > 1_000_000_000, h[0]
PY
send call show ShowLast
sleep 0.5
[ "$(count displayed Displayed)" = 1 ] && echo "ok: ShowLast shows the newest notification of the history" || { echo "FAIL: $(reply displayed) displayed"; failed=1; }
before=$(grep -c "^closed $(id paused) " "$work/results")
send call top2 CloseTop
sleep 0.5
[ "$(grep -c "^closed $(id paused) " "$work/results")" = "$before" ] && echo "ok: no second NotificationClosed" || { echo "FAIL: a second NotificationClosed"; failed=1; }
send call clear ClearHistory
[[ "$(reply clear)" =~ ^\[[0-9]+\]$ ]] && [ "$(count history History)" = 0 ] && echo "ok: ClearHistory empties the history" || { echo "FAIL: ClearHistory $(reply clear), $(reply history) left"; failed=1; }

# A notification with one URL and no action: a left click opens the URL.
send call close-all-url CloseAll
send notify url Url 'body=see\shttps://example.org/x\sor\snot'
sleep 0.6
input move 1000 40
input press
input release
input move 400 400
expect_line "^closed $(id url) 2$" "a left click on a URL closes the notification"
for _ in $(seq 30); do [ -s "$fakebin/opened" ] && break; sleep 0.1; done
[ "$(cat "$fakebin/opened" 2>/dev/null)" = "https://example.org/x" ] && echo "ok: and opens its URL with xdg-open" || { echo "FAIL: xdg-open got: $(cat "$fakebin/opened" 2>/dev/null)"; failed=1; }

# After an action, the window of the desktop-entry hint gets the focus:
# river ignores xdg-activation.
open a
expect_state a "activated=1" "a has the focus"
open b
expect_state b "activated=1" "b has the focus"
send notify focus Focus actions=default,Go desktop=a
sleep 0.6
input move 1000 40
input press
input release
# On the bar, not on a window: the focus follows the pointer (sloppy_focus).
input move 640 10
expect_line "^action $(id focus) default$" "the action of the notification of a"
expect_state a "activated=1" "a gets the focus after the action"
close a
close b

# The lock screen holds the notifications; they show after the unlock.
mkfifo "$work/lock"
python3 "$TEST_LOCK" "$work/lock" "$work/lock.state" &
pids+=("$!")
exec {lock_fd}>"$work/lock"
for _ in $(seq 50); do [ "$(cat "$work/lock.state" 2>/dev/null)" = locked ] && break; sleep 0.1; done
[ "$(cat "$work/lock.state" 2>/dev/null)" = locked ] && echo "ok: the session is locked" || { echo "FAIL: the lock: $(cat "$work/lock.state" 2>/dev/null)"; failed=1; }
send notify locked Locked timeout=0
sleep 0.5
[ "$(count displayed Displayed) $(count waiting Waiting)" = "0 1" ] && echo "ok: no notification shows on the lock screen" || { echo "FAIL: $(reply displayed) displayed, $(reply waiting) waiting while locked"; failed=1; }
echo unlock >&"$lock_fd"
for _ in $(seq 50); do [ "$(cat "$work/lock.state" 2>/dev/null)" = unlocked ] && break; sleep 0.1; done
sleep 0.5
[ "$(count displayed Displayed)" = 1 ] && echo "ok: the notification shows after the unlock" || { echo "FAIL: $(reply displayed) displayed after the unlock"; failed=1; }
send call close-all-lock CloseAll

# The limit: 19 rows and "(N more)" with 21 notifications.
for i in $(seq 21); do send notify "many$i" "Many\\s$i" timeout=0; done
sleep 0.5
[ "$(count displayed Displayed) $(count waiting Waiting)" = "19 2" ] && echo "ok: 19 notifications show and 2 wait" || { echo "FAIL: $(reply displayed) displayed, $(reply waiting) waiting"; failed=1; }
shot many

# The timeout of a notification goes slower lower on the screen, and does
# not go below the bottom of the output. 17 notifications without a
# timeout fill the column; a low one (the last row) with a timeout of 1 s
# is below the output, and expires only after it moves up.
send call close-all-many CloseAll
for i in $(seq 17); do send notify "fill$i" "Fill\\s$i" timeout=0; done
send notify below Below urgency=0 timeout=1000
no_line "^closed $(id below) " "a notification below the screen does not expire" 3
for i in $(seq 17); do send close "$(id "fill$i")"; done
expect_line "^closed $(id below) 1$" "it expires after it moves up" 4

# A raw image (the icon drive-harddisk of SE98) and a progress bar in a
# client color (the selection color of "Teal").
send call close-all2 CloseAll
send notify image 'Copying\sfiles' imagefile="$TEST_ICON" value=50 hlcolor=#008489 'body=12\sof\s24\sfiles' timeout=0
shot image
# The two waiting "Many" notifications show above it.
read -r image_top bottom _ _ <<<"$(boxes "$work/image.png" | tail -1)"
# The icon: 32 x 32 at x 870 (the frame and the padding). The opaque pixels
# of the file at the best row.
icon=$(python3 - "$work/image.png" "$TEST_ICON" "$image_top" "$bottom" <<'PY'
import sys
from PIL import Image
shot = Image.open(sys.argv[1]).convert("RGB").load()
icon = Image.open(sys.argv[2]).convert("RGBA")
opaque = [(x, y, icon.getpixel((x, y))[:3]) for x in range(icon.width) for y in range(icon.height) if icon.getpixel((x, y))[3] == 255]
top, bottom = int(sys.argv[3]), int(sys.argv[4])
best = max(sum(1 for x, y, c in opaque if shot[870 + x, oy + y] == c) for oy in range(top, bottom - icon.height))
print(best, len(opaque))
PY
)
read -r matched opaque <<<"$icon"
[ "$opaque" -gt 0 ] && [ "$matched" = "$opaque" ] && echo "ok: the raw image shows as a 32 x 32 icon ($matched pixels)" || { echo "FAIL: $matched of $opaque pixels of the icon"; failed=1; }
progress=$(python3 - "$work/image.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
print(sum(1 for x in range(856, 1276) for y in range(24, 720) if px[x, y] == (0x00, 0x84, 0x89)))
PY
)
[ "$progress" -ge 1000 ] && echo "ok: the progress bar shows in the client color ($progress pixels)" || { echo "FAIL: $progress pixels of the progress bar"; failed=1; }
# The progress bar is a sunken text box, from x 870 to 1261 and 18 pixels
# high, 17 pixels above the bottom: the outer edge (shadow, highlight), the
# inner edge (frame, face), the window color inside, and the progress at
# the left.
bar=$(for xy in "870 $((bottom - 35))" "1261 $((bottom - 18))" "871 $((bottom - 34))" "1260 $((bottom - 19))" "1200 $((bottom - 27))" "900 $((bottom - 27))"; do
  pixel "$work/image.png" $xy
done | tr '\n' ' ')
[ "$bar" = "808080 ffffff 404040 d4d0c8 d4d0c8 008489 " ] && echo "ok: the progress bar is a sunken text box" || { echo "FAIL: the progress bar: $bar"; failed=1; }

# The theme changes to "Teal" (the version of win-classic-theme in
# flake.lock: the window color #c0c0c0 with the frame #000000, the title
# from #008080 to #00ccd8): the notifications take its colors without a new
# notification.
send call close-all3 CloseAll
send notify themed 'Downloading' value=30 'body=kwm-0.4.tar.gz' timeout=0
kill -USR1 "$portal"
sleep 1
shot theme
read -r top bottom body border <<<"$(boxes "$work/theme.png" | head -1)"
[ "$body" = c0c0c0 ] && echo "ok: the colors of the new theme" || { echo "FAIL: the body after the theme change: $body"; failed=1; }
# The frame color of Teal is the black of the desktop: boxes does not see
# the last row of the frame.
colors=$(bezel "$work/theme.png" "$top" $((bottom + 1)))
[ "$colors" = "c0c0c0 ffffff 808080 000000 / c0c0c0 ffffff 808080 000000" ] && echo "ok: the frame and the close button in the new theme" || { echo "FAIL: the frame and the close button: $colors"; failed=1; }
[ "$(pixel "$work/theme.png" 858 $((top + 2)))" = 008080 ] && echo "ok: the title row of the new theme" || { echo "FAIL: the title row of the new theme: $(pixel "$work/theme.png" 858 $((top + 2)))"; failed=1; }
bar="$(pixel "$work/theme.png" 900 $((bottom - 27))) $(pixel "$work/theme.png" 1200 $((bottom - 27)))"
[ "$bar" = "f29718 c0c0c0" ] && echo "ok: the progress bar: the accent color of the bar on the window color of the theme" || { echo "FAIL: the progress bar of the theme: $bar"; failed=1; }
[ "$(text_in_caption "$work/theme.png" "$top" ffffff)" -ge 20 ] && echo "ok: the name in the title text color of Teal" || { echo "FAIL: no white name on Teal"; failed=1; }

# Without the name of the program, the title row has no text.
send call close-all4 CloseAll
send notify anonymous Anonymous app= timeout=0
shot anonymous
read -r top _ _ _ <<<"$(boxes "$work/anonymous.png" | head -1)"
[ "$(text_in_caption "$work/anonymous.png" "$top" ffffff)" = 0 ] && echo "ok: no name, no text in the title row" || { echo "FAIL: text in the title row without a name"; failed=1; }

if ! grep -q "request org.freedesktop.Notifications: owner" "$work/river.log"; then
  echo "FAIL: kwm is not the owner of org.freedesktop.Notifications"
  failed=1
fi

if [ "$failed" -ne 0 ]; then
  echo "kwm-test-notify: the log of kwm:" >&2
  grep -E 'notify|error|warn' "$work/river.log" | tail -100 >&2
  exit 1
fi
