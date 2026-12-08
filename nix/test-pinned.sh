# Tests the window rules of config.def.zon with `.sticky = true`: the prompt
# of OpenSnitch and the prompt of pinentry-gnome3 (gcr-prompter) float and show
# on all tags. The other windows of OpenSnitch float on one tag. Run it with
# the environment of `kwm-test-pinned` in tests.nix.
#
# Usage: kwm-test-pinned
set -euo pipefail

TEST_NAME=pinned

# shellcheck source=test-lib.sh
source "$TEST_LIB"

start_input

# tag <n>: Super+<n> shows tag n.
tag() {
  wtype -s 200 -M logo -s 100 -k "$1" -s 100 -m logo
  sleep 1
}

# expect_shown <name> <0|1> <description>: the screen shows the pixels of
# test-client.py (#406080), or it does not. The test shows one window at a time.
expect_shown() {
  grim "$work/$1.png"
  local shown
  shown=$(python3 - "$work/$1.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
print(int(any(color == (64, 96, 128) for _, color in image.getcolors(image.width * image.height))))
PY
)
  if [ "$shown" = "$2" ]; then
    echo "ok: $3"
  else
    echo "FAIL: $3 (window $1: shown=$shown)"
    failed=1
  fi
}

# check <name> <0|1> <description> [flags of test-client.py]: open the window
# on tag 1, then show tag 2.
check() {
  open "$1" "${@:4}"
  expect_state "$1" " activated=1 .* tiled=0 " "$3: the window floats"
  expect_shown "$1" 1 "$3: the window shows on its tag"
  tag 2
  expect_shown "$1" "$2" "$3: on tag 2, the window shows=$2"
  tag 1
  close "$1"
}

check plain 0 "a floating window without a rule" --fixed
check gcr-prompter 1 "the prompt of pinentry-gnome3"
check prompt 1 "the prompt of OpenSnitch" \
  --app-id=opensnitch_ui "--title=OpenSnitch v1.7.0"
check node-prompt 1 "the prompt of OpenSnitch for a node" \
  --app-id=opensnitch_ui "--title=unix:/local - OpenSnitch v1.7.0"
check stats 0 "the statistics of OpenSnitch" \
  --app-id=opensnitch_ui "--title=OpenSnitch Network Statistics 1.7.0"

if [ "$failed" -ne 0 ]; then
  echo "kwm-test-pinned: the log of kwm:" >&2
  grep -E "rule|sticky|tag" "$work/river.log" | tail -60 >&2 || true
  exit 1
fi
echo "kwm-test-pinned: all tests passed"
