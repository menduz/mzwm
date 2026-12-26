# The shared part of the tests of kwm: river with the headless backend of
# wlroots, kwm with config.def.zon, and the windows of test-client.py. A test
# script sources this file. Run the test with the environment of tests.nix.
#
# The script sets TEST_NAME before it sources this file.

work=$(mktemp -d)
pids=()
cleanup() {
  for pid in "${pids[@]}"; do
    kill "$pid" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT

unset GTK_THEME DISPLAY WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE \
  XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME LD_PRELOAD

# A home that holds no setting of the user. kwm reads config.def.zon.
export HOME=$work/home
export XDG_CONFIG_HOME=$work/config
export XDG_RUNTIME_DIR=$work/run
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

# A test can give a configuration of kwm in TEST_KWM_CONFIG. Else kwm reads
# config.def.zon.
if [ -n "${TEST_KWM_CONFIG:-}" ]; then
  mkdir -p "$XDG_CONFIG_HOME/kwm"
  printf '%s\n' "$TEST_KWM_CONFIG" >"$XDG_CONFIG_HOME/kwm/config.zon"
fi

export WLR_BACKENDS=headless
export WLR_RENDERER=pixman
export WLR_HEADLESS_OUTPUTS=1
export WLR_LIBINPUT_NO_DEVICES=1

# The GTK of kwm (the menus of the tray): the Wayland backend, the cairo
# renderer, because the sandbox has no GPU, and no accessibility bus, which
# the sandbox does not have (GTK warns about it). The wrapper of kwm gives
# the GSettings schemas and the data directories of GTK.
export GDK_BACKEND=wayland
export GSK_RENDERER=cairo
export GTK_A11Y=none

dbus-daemon --config-file="$DBUS_SESSION_CONF" --fork \
  --print-address=3 --print-pid=4 3>"$work/bus-address" 4>"$work/bus-pid"
pids+=("$(cat "$work/bus-pid")")
DBUS_SESSION_BUS_ADDRESS=$(cat "$work/bus-address")
export DBUS_SESSION_BUS_ADDRESS

# A test can define before_river: it runs on the session bus before kwm
# starts, for example a service that kwm reads at its start.
if declare -F before_river >/dev/null; then
  before_river
fi

# A test can give the command of kwm in TEST_KWM_COMMAND, for example with
# LD_PRELOAD. river runs it with sh -c.
river -no-xwayland -c "${TEST_KWM_COMMAND:-kwm -log-level debug}" >"$work/river.log" 2>&1 &
pids+=("$!")

for _ in $(seq 100); do
  socket=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -name 'wayland-*' ! -name '*.lock' -print -quit)
  [ -n "$socket" ] && break
  sleep 0.1
done
if [ -z "${socket:-}" ]; then
  echo "kwm-test-$TEST_NAME: river did not start" >&2
  cat "$work/river.log" >&2
  exit 1
fi
WAYLAND_DISPLAY=$(basename "$socket")
export WAYLAND_DISPLAY
sleep 1

declare -A client
failed=0

# open <name> [flags of test-client.py]
open() {
  python3 "$TEST_CLIENT" "$1" "$work/$1.state" "${@:2}" &
  client[$1]=$!
  pids+=("$!")
}

# close <name>
close() {
  kill "${client[$1]}"
  wait "${client[$1]}" 2>/dev/null || true
}

# expect_state <name> <regex> <description>: the state line of the window
# matches the extended regex, and keeps it for one second.
expect_state() {
  local file=$work/$1.state
  for _ in $(seq 50); do
    if grep -qsE "$2" "$file"; then
      sleep 1
      if grep -qsE "$2" "$file"; then
        echo "ok: $3"
        return
      fi
    fi
    sleep 0.1
  done
  echo "FAIL: $3 (window $1: $(cat "$file" 2>/dev/null || echo 'no configure'))"
  failed=1
}

# start_input: a virtual keyboard and a virtual pointer (test-input.py). The
# pointer starts at the top left corner of the output.
start_input() {
  mkfifo "$work/input"
  python3 "$TEST_INPUT" "$work/input" "$work/input.done" 1280 720 &
  pids+=("$!")
  exec {input_fd}>"$work/input"
  input_count=0
  for _ in $(seq 50); do
    [ -s "$work/input.done" ] && return
    sleep 0.1
  done
  echo "kwm-test-$TEST_NAME: test-input.py did not start" >&2
  exit 1
}

# input <command>: give a command to test-input.py and wait until it is done.
input() {
  echo "$*" >&"$input_fd"
  input_count=$((input_count + 1))
  for _ in $(seq 50); do
    [ "$(cat "$work/input.done" 2>/dev/null)" = "$input_count" ] && sleep 0.2 && return
    sleep 0.1
  done
  echo "kwm-test-$TEST_NAME: test-input.py did not do: $*" >&2
  exit 1
}

# expect_exit <name> <description>: the client of the window stops.
expect_exit() {
  for _ in $(seq 50); do
    if ! kill -0 "${client[$1]}" 2>/dev/null; then
      echo "ok: $2"
      return
    fi
    sleep 0.1
  done
  echo "FAIL: $2 (the client of window $1 runs)"
  failed=1
  close "$1"
}

# captions <png> <rrggbb> [<rrggbb> <width>]: each caption of the color, one
# line "x y rows" for each, from the top. A caption is a run of rows with a
# horizontal run of at least 50 pixels of the color. With a second color, the caption is a
# gradient from the first color to the second one over <width> pixels (the
# caption of the focused window).
captions() {
  python3 - "$@" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
def rgb(hex_color):
    return tuple(int(hex_color[i:i + 2], 16) for i in (0, 2, 4))
def gradient(a, b, x, span):
    return tuple(ca + ((cb - ca) * x + span // 2) // span for ca, cb in zip(a, b))
if len(sys.argv) > 3:
    start, end, span = rgb(sys.argv[2]), rgb(sys.argv[3]), int(sys.argv[4]) - 1
    wanted = {gradient(start, end, x, span) for x in range(span + 1)}
else:
    wanted = {rgb(sys.argv[2])}
pixels = image.load()
width, height = image.size
# The longest horizontal run of the color in a row, as (left, length). A
# border of another window can have the color too, thus the run is the
# caption, not the leftmost pixel.
def longest(y):
    best, start = (0, 0), None
    for x in range(width + 1):
        if x < width and pixels[x, y] in wanted:
            if start is None:
                start = x
        elif start is not None:
            if x - start > best[1]:
                best = (start, x - start)
            start = None
    return best
# A caption is a run of rows whose runs of 50 pixels or more overlap. The
# title text cuts some rows: the caption starts at the smallest left end.
runs = []
group = None
for y in range(height + 1):
    left, length = longest(y) if y < height else (0, 0)
    if length >= 50 and group is not None and left < group[1] and left + length > group[0]:
        group = [min(group[0], left), max(group[1], left + length), group[2]]
        continue
    if group is not None and y - group[2] >= 10:
        runs.append((group[0], group[2], y - group[2]))
    group = [left, left + length, y] if length >= 50 else None
for run in runs:
    print(*run)
PY
}
