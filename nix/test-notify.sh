# Tests the notifications of kwm: the server on the session bus, the
# drawing, the pointer, the pause, the history and the control methods. Run
# it with the environment of `kwm-test-notify` in tests.nix. Refer to
# src/kwm/notify.zig and doc/dunst.md.
#
# test-notify.py is the client. The output is 1280x720 and the bar of
# config.def.zon is 20 pixels high: a notification is 420 pixels wide, 4
# pixels from the right edge (x 856 to 1275), and the first one starts at
# y 24. There is no GTK theme, so a notification has the background without
# a theme, #0e1419. The other colors come from the background
# (notify_colors.zig): the 3D edges highlight #2b3339, shadow #090e11 and
# frame #040708, the title bar from #090e11 at the left to #565a5e at the
# right, with white text. The frame of a palette window is 4 pixels: the
# outline in the frame color (#040708), the two raised edges, and 1 pixel of
# background. A critical notification flashes between #ff3333 with the
# outline #ff7070 (bar.widget_colors) and these colors.
#
# The menu of the actions is a script in place of rofi: it keeps its rows
# and chooses the second row.
#
# Usage: kwm-test-notify
#
# With TEST_SCREENSHOT_DIR, the test writes notify-*.png there.
set -euo pipefail

TEST_NAME=notify

menu_script=$(mktemp -d)/menu
printf '#!%s\ncat >"$HOME/menu-rows"\necho 1\n' "$(command -v bash)" >"$menu_script"
chmod +x "$menu_script"
TEST_KWM_CONFIG=$(python3 - "$TEST_DEFAULT_CONFIG" "$menu_script" <<'PY'
import re
import sys
text = open(sys.argv[1]).read()
text, n = re.subn(r'\.menu_command = \.\{.*?\n            \},', '.menu_command = .{ "%s" },' % sys.argv[2], text, flags=re.S)
assert n == 1, n
print(text)
PY
)
grep -q "$menu_script" <<<"$TEST_KWM_CONFIG"

# Two GTK themes: the first has no title colors (the colors without a
# theme), the second has them. The settings portal gives the first, and the
# second at SIGUSR1.
themes=$(mktemp -d)
mkdir -p "$themes/themes/notify-test-a/xfwm4" "$themes/themes/notify-test-b/xfwm4"
printf 'active_text_color=#112233\n' >"$themes/themes/notify-test-a/xfwm4/themerc"
printf 'active_color_1=#336699\nactive_text_color=#ffffff\n' >"$themes/themes/notify-test-b/xfwm4/themerc"
export XDG_DATA_DIRS=$themes

# xdg-open writes the URL that it gets, for the URLs of the notifications.
fakebin=$(mktemp -d)
printf '#!%s\necho "$1" >>"%s/opened"\n' "$(command -v bash)" "$fakebin" >"$fakebin/xdg-open"
chmod +x "$fakebin/xdg-open"
export PATH=$fakebin:$PATH

before_river() {
  python3 "$TEST_PORTAL" "$work/portal.ready" notify-test-a notify-test-b 2>"$work/portal.log" &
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

# boxes <png>: one line "top bottom bg border" for each notification at the
# right of the output, from the top: the rows of the border column (x 856)
# with the outline color, and the background color inside (at the bottom
# left, inside the frame).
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
y = 0
while y < height:
    border = px[left, y]
    if border == px[left - 1, y]:
        y += 1
        continue
    top = y
    while y < height and px[left, y] == border and px[left - 1, y] != border:
        y += 1
    print(top, y, hexc(px[left + 5, y - 6]), hexc(border))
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
read -r top bottom bg border <<<"$(boxes "$work/one.png" | head -1)"
[ "$top" = 24 ] && echo "ok: the notification is below the bar ($top)" || { echo "FAIL: the notification starts at y $top"; failed=1; }
[ "$bg $border" = "0e1419 040708" ] && echo "ok: the colors without a theme" || { echo "FAIL: the colors are $bg $border"; failed=1; }
# The timeout: NotificationClosed(1, expired) after 2.5 s, not before.
no_line '^closed 1 ' "no NotificationClosed before the timeout" 1.5
expect_line '^closed 1 1$' "NotificationClosed(1, 1) after the timeout" 3

# The frame: the outline, the outer edge (face at the top, frame at the
# bottom), the inner edge (highlight at the top, shadow at the bottom).
edges="$(for y in $top $((top + 1)) $((top + 2)) $((bottom - 2)) $((bottom - 3)); do pixel "$work/one.png" 1000 "$y"; done | tr '\n' ' ')"
[ "$edges" = "040708 0e1419 2b3339 040708 090e11 " ] && echo "ok: the frame of a palette window" || { echo "FAIL: the frame: $edges"; failed=1; }
# The title bar: a gradient inside the frame, and the name of the program
# (the app "test") in white at the left.
caption="$(pixel "$work/one.png" 860 $((top + 5))) $(pixel "$work/one.png" 1271 $((top + 5)))"
[ "$caption" = "090e11 565a5e" ] && echo "ok: the title bar is a gradient from the background" || { echo "FAIL: the title bar: $caption"; failed=1; }
white_in_caption() {
  python3 - "$1" "$2" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
top = int(sys.argv[2])
print(sum(1 for x in range(860, 1240) for y in range(top + 4, top + 16) if px[x, y] == (255, 255, 255)))
PY
}
[ "$(white_in_caption "$work/one.png" "$top")" -ge 20 ] && echo "ok: the title bar shows the name of the program" || { echo "FAIL: no name in the title bar"; failed=1; }
[ "$(pixel "$work/one.png" 1276 40)" != "$border" ] && [ "$(pixel "$work/one.png" 1275 40)" = "$border" ] \
  && echo "ok: the notification is 4 pixels from the right edge" || { echo "FAIL: the right edge"; failed=1; }

# A critical notification shows first and flashes: some screenshots show it
# in the alert colors, others in the colors without a theme. A client color
# wins over the default.
send notify low Low urgency=0
send notify crit Critical urgency=2 'body=Line\s1<br>Line\s2'
send notify blue Blue bgcolor=#2040ff frcolor=#00ff00
shot colors
mapfile -t rows < <(boxes "$work/colors.png")
[ "${#rows[@]}" -ge 3 ] && echo "ok: three notifications show" || { echo "FAIL: ${#rows[@]} notifications show"; failed=1; }
phases=$(for i in $(seq 12); do grim "$work/blink-$i.png"; boxes "$work/blink-$i.png" | head -1 | cut -d' ' -f3-; sleep 0.07; done | sort -u | tr '\n' ,)
[ "$phases" = "0e1419 040708,ff3333 ff7070," ] && echo "ok: the critical one is first and flashes in the alert colors" || { echo "FAIL: the colors of the first one: $phases"; failed=1; }
# After the pointer was on it once, it does not flash again: the colors
# without a theme, with the border of the alert.
input move 1000 40
sleep 0.3
input move 400 400
phases=$(for i in $(seq 12); do grim "$work/seen-$i.png"; boxes "$work/seen-$i.png" | head -1 | cut -d' ' -f3-; sleep 0.07; done | sort -u | tr '\n' ,)
[ "$phases" = "0e1419 ff7070," ] && echo "ok: after the pointer, the critical one stops to flash and keeps the border of the alert" || { echo "FAIL: the colors after the pointer: $phases"; failed=1; }
printf '%s\n' "${rows[@]}" | grep -q ' 2040ff 00ff00$' && echo "ok: the colors of the client" || { echo "FAIL: no box with the colors of the client"; failed=1; }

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
# right edge and its bottom 16 pixels in from the edges of the
# notification (the frame and the padding). The bevel has the 3D edges of
# the background: highlight #2b3339, shadow #090e11 and frame #040708.
send notify buttons Buttons actions=default,Open,yes,Yes,no,No
shot buttons
read -r top bottom _ _ <<<"$(boxes "$work/buttons.png" | head -1)"
low=$((bottom - 17))
[ "$(pixel "$work/buttons.png" 1259 "$low") $(pixel "$work/buttons.png" 1258 $((low - 1))) $(pixel "$work/buttons.png" 1185 $((low - 5)))" = "040708 090e11 2b3339" ] \
  && echo "ok: a raised button in the bottom right corner" \
  || { echo "FAIL: the button: $(pixel "$work/buttons.png" 1259 "$low") $(pixel "$work/buttons.png" 1258 $((low - 1))) $(pixel "$work/buttons.png" 1185 $((low - 5)))"; failed=1; }
input move 1225 $((low - 8))
input press
shot buttons-down
[ "$(pixel "$work/buttons-down.png" 1185 $((low - 5)))" = 040708 ] && echo "ok: a pressed button is sunken" || { echo "FAIL: the pressed button: $(pixel "$work/buttons-down.png" 1185 $((low - 5)))"; failed=1; }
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
# end of the title bar (x 1258 to 1269), the glyph in white. A click closes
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
print(sum(1 for x in range(1258, 1270) for y in range(top + 4, top + 24) if px[x, y] == (255, 255, 255)))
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
# menu of the actions; the script chooses the second row.
send notify menu Menu actions=one,First,two,Second
sleep 0.6
send call action0 Action u:0
expect_line "^action $(id menu) two$" "the menu of the actions invokes the chosen action"
if [ "$(cat "$HOME/menu-rows" 2>/dev/null)" = "$(printf 'First\nSecond')" ]; then
  echo "ok: the menu shows the labels of the actions"
else
  echo "FAIL: the rows of the menu: $(cat "$HOME/menu-rows" 2>/dev/null)"
  failed=1
fi
send close "$(id menu)"
expect_line "^closed $(id menu) 3$" "CloseNotification closes it"

# The pointer on a notification stops its timeout.
send notify hover Hover timeout=1500
sleep 0.6
input move 1000 40
no_line "^closed $(id hover) " "no expiry while the pointer is on the notification" 3
input move 400 400
expect_line "^closed $(id hover) 1$" "it expires after the pointer leaves" 4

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

# A raw image and a progress bar.
send call close-all2 CloseAll
send notify image Image image=4x4:ff0000ff value=50 hlcolor=#00ff00 timeout=0
shot image
red=$(python3 - "$work/image.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
print(sum(1 for x in range(856, 1276) for y in range(24, 720) if px[x, y] == (255, 0, 0)))
PY
)
green=$(python3 - "$work/image.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
px = image.load()
print(sum(1 for x in range(856, 1276) for y in range(24, 720) if px[x, y] == (0, 255, 0)))
PY
)
[ "$red" -ge 900 ] && echo "ok: the raw image shows as a 32 x 32 icon ($red red pixels)" || { echo "FAIL: $red red pixels"; failed=1; }
[ "$green" -ge 1000 ] && echo "ok: the progress bar shows in the client color ($green pixels)" || { echo "FAIL: $green green pixels of the progress bar"; failed=1; }
# The progress bar is a sunken text box, from x 872 to 1259 and 18 pixels
# high, 16 pixels above the bottom: the outer edge (shadow, highlight), the
# inner edge (frame, face), the background inside, and the progress at the
# left.
# The two waiting "Many" notifications show above it.
read -r _ bottom _ _ <<<"$(boxes "$work/image.png" | tail -1)"
bar=$(for xy in "872 $((bottom - 34))" "1259 $((bottom - 17))" "873 $((bottom - 33))" "1258 $((bottom - 18))" "1200 $((bottom - 25))" "900 $((bottom - 25))"; do
  pixel "$work/image.png" $xy
done | tr '\n' ' ')
[ "$bar" = "090e11 2b3339 040708 0e1419 0e1419 00ff00 " ] && echo "ok: the progress bar is a sunken text box" || { echo "FAIL: the progress bar: $bar"; failed=1; }

# The theme changes: the notifications take the colors of the title bar
# of the new theme, without a new notification.
send call close-all3 CloseAll
send notify themed Themed value=30 timeout=0
kill -USR1 "$portal"
sleep 1
shot theme
read -r _ bottom bg border <<<"$(boxes "$work/theme.png" | head -1)"
[ "$bg $border" = "336699 112335" ] && echo "ok: the colors of the title bar of the theme" || { echo "FAIL: the colors after the theme change: $bg $border"; failed=1; }
bar="$(pixel "$work/theme.png" 900 $((bottom - 25))) $(pixel "$work/theme.png" 1200 $((bottom - 25)))"
[ "$bar" = "f29718 336699" ] && echo "ok: the progress bar: the accent color of the bar on the background of the theme" || { echo "FAIL: the progress bar of the theme: $bar"; failed=1; }

# Without the name of the program, the title bar has no text.
send call close-all4 CloseAll
send notify anonymous Anonymous app= timeout=0
shot anonymous
read -r top _ _ _ <<<"$(boxes "$work/anonymous.png" | head -1)"
[ "$(white_in_caption "$work/anonymous.png" "$top")" = 0 ] && echo "ok: no name, no text in the title bar" || { echo "FAIL: text in the title bar without a name"; failed=1; }

if ! grep -q "request org.freedesktop.Notifications: owner" "$work/river.log"; then
  echo "FAIL: kwm is not the owner of org.freedesktop.Notifications"
  failed=1
fi

if [ "$failed" -ne 0 ]; then
  echo "kwm-test-notify: the log of kwm:" >&2
  grep -E 'notify|error|warn' "$work/river.log" | tail -100 >&2
  exit 1
fi
