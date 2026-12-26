# Tests the NVIDIA GPUs of the temperature widget (FEATURES.md WG11): kwm
# reads them from NVML in a thread, opens NVML only for a reading, reads only
# while a GPU is awake, logs each cause one time, and shows the GPUs again
# after a reading that succeeds. Run it with the environment of
# `kwm-test-nvml` in tests.nix.
#
# The headless test has no NVIDIA GPU. TEST_FAKE_NVML is a directory with a
# fake libnvidia-ml.so.1 (fake-nvml.c, one GPU at 145°C), which kwm finds
# with LD_LIBRARY_PATH; KWM_TEST_PCI_DEVICES is a directory of fake PCI
# devices in the place of /sys/bus/pci/devices. The widget shows only from
# 140°C (.show), so only the fake GPU shows it, in the critical color.
#
# Usage: kwm-test-nvml
#
# With TEST_SCREENSHOT_DIR, the test writes nvml.png there: the screen with
# the temperature of the fake GPU.
set -euo pipefail

TEST_NAME=nvml

# config.def.zon with only the temperature widget, at the right end.
TEST_KWM_CONFIG=$(python3 - "$TEST_DEFAULT_CONFIG" <<'PY'
import re
import sys

config = open(sys.argv[1]).read()
config = re.sub(r"^        \.center = \.\{\n.*?^        \},\n", "", config, count=1, flags=re.M | re.S)
config, right = re.subn(r"^        \.right = \.\{\n.*?^        \},\n", "        .right = .{},\n",
                        config, count=1, flags=re.M | re.S)
config, end = re.subn(r"^        \.end = \.\{\n.*?^        \},\n",
                      "        .end = .{ .{ .temperature = .{ .format = .celsius, .nvidia_smi = true,"
                      " .show = 140, .interval = 1000 } } },\n",
                      config, count=1, flags=re.M | re.S)
if right != 1 or end != 1:
    sys.exit("kwm-test-nvml: config.def.zon has no right or end widgets")
print(config, end="")
PY
)

before_river() {
  nvml=$work/nvml
  mkdir -p "$nvml/counts"
  echo init >"$nvml/mode"
  export LD_LIBRARY_PATH=$TEST_FAKE_NVML${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
  export FAKE_NVML_MODE=$nvml/mode
  export FAKE_NVML_COUNTS=$nvml/counts
  export KWM_TEST_PCI_DEVICES=$nvml/pci
}

# shellcheck source=test-lib.sh
source "$TEST_LIB"

device=$nvml/pci/0000:01:00.0

# calls <name>: the number of calls of the fake library (init, open, shutdown).
calls() {
  if [ -e "$nvml/counts/$1" ]; then stat -c %s "$nvml/counts/$1"; else echo 0; fi
}

# red: the number of pixels of the critical color in the bar.
red() {
  grim "$work/screen.png"
  python3 - "$work/screen.png" <<'PY'
import sys
from PIL import Image
image = Image.open(sys.argv[1]).convert("RGB")
pixels = image.load()
width = image.size[0]
print(sum(1 for x in range(width) for y in range(30) if pixels[x, y] == (0xff, 0x33, 0x33)))
PY
}

# log_lines <cause>: the lines of the log of kwm with this cause.
log_lines() {
  grep -c "nvml: no NVIDIA GPU temperatures: $1" "$work/river.log" || true
}

check() {
  if eval "$2"; then
    echo "ok: $1"
  else
    echo "FAIL: $1 ($3)"
    failed=1
  fi
}

# wait_for <condition>: up to 8 s. The widgets update at most each second.
wait_for() {
  for _ in $(seq 80); do
    eval "$1" && return 0
    sleep 0.1
  done
  return 1
}

# closed: nvmlInit and nvmlShutdown are in pairs when no reading runs. A
# reading can run at the moment of the count, thus count again.
closed() {
  for _ in $(seq 20); do
    [ "$(calls open)" = "$(calls shutdown)" ] && return 0
    sleep 0.05
  done
  return 1
}

# Without an NVIDIA GPU, kwm does not load the library.
sleep 2
check "without an NVIDIA GPU, kwm does not open NVML" '[ "$(calls init)" = 0 ]' "init: $(calls init)"
check "without an NVIDIA GPU, kwm logs nothing about NVML" '! grep -q "nvml:" "$work/river.log"' \
  "$(grep "nvml:" "$work/river.log" || true)"

# An NVIDIA GPU that is awake, without its driver: nvmlInit fails.
mkdir -p "$device/power"
echo 0x10de >"$device/vendor"
echo 0x030000 >"$device/class"
echo active >"$device/power/runtime_status"
wait_for '[ "$(calls init)" -ge 3 ]' || true
check "an awake GPU gives readings" '[ "$(calls init)" -ge 3 ]' "init: $(calls init)"
check "without the driver, kwm logs the cause one time" '[ "$(log_lines no_driver)" = 1 ]' \
  "$(log_lines no_driver) lines"
check "without the driver, the widget shows no GPU" '[ "$(red)" = 0 ]' "$(red) red pixels"

# The driver: the widget shows the GPU.
echo ok >"$nvml/mode"
wait_for '[ "$(red)" -gt 0 ]' || true
check "with the driver, the widget shows the GPU at 145°C" '[ "$(red)" -gt 0 ]' "no red pixels"
if [ -n "${TEST_SCREENSHOT_DIR:-}" ]; then
  cp "$work/screen.png" "$TEST_SCREENSHOT_DIR/nvml.png"
fi
sleep 1
check "each reading closes NVML" closed "open: $(calls open), shutdown: $(calls shutdown)"
check "kwm starts no nvidia-smi" '! pgrep -x nvidia-smi >/dev/null' "nvidia-smi runs"

# An error after nvmlInit: no GPU, one line in the log, NVML closed.
echo count >"$nvml/mode"
wait_for '[ "$(red)" = 0 ]' || true
check "after an error of NVML, the widget shows no GPU" '[ "$(red)" = 0 ]' "$(red) red pixels"
sleep 2.5
check "kwm logs the error one time" '[ "$(log_lines read_failed)" = 1 ]' "$(log_lines read_failed) lines"
check "a reading that fails closes NVML" closed "open: $(calls open), shutdown: $(calls shutdown)"

# The error goes: the next reading shows the GPU again.
echo ok >"$nvml/mode"
wait_for '[ "$(red)" -gt 0 ]' || true
check "a reading that succeeds shows the GPU again" '[ "$(red)" -gt 0 ]' "no red pixels"

# The GPU sleeps: no reading, and the widget shows no GPU.
echo suspended >"$device/power/runtime_status"
sleep 1
before=$(calls init)
sleep 2.5
check "kwm does not open NVML while the GPU sleeps" '[ "$(calls init)" = "$before" ]' \
  "init: $before, then $(calls init)"
check "while the GPU sleeps, the widget shows no GPU" '[ "$(red)" = 0 ]' "$(red) red pixels"
check "NVML is closed while the GPU sleeps" closed "open: $(calls open), shutdown: $(calls shutdown)"

if [ "$failed" -ne 0 ]; then
  echo "kwm-test-nvml: the log of kwm:" >&2
  grep -E "nvml|widget|panic|error" "$work/river.log" | tail -30 >&2 || true
  exit 1
fi
echo "kwm-test-nvml: all tests passed"
