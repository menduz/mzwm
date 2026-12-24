#!/usr/bin/env bash
# Run the tests of the modules without Wayland objects: lib (src/lib/, the
# logic of kwm) and the playground (src/playground/). They need no system
# library and no build graph, thus no environment of kwm: only the Zig of
# kwm (0.17; `playground/build.sh` leaves one in .zig-cache/playground/env.sh
# after its first run, and this script takes it when the zig on PATH is
# another version). About a second.
#
#   playground/test.sh               # lib, then the playground
#   playground/test.sh lib           # only lib
#
# `zig build test` (in the environment of kwm) runs these and the tests of
# wm, config and the executable.
set -euo pipefail

kwm=$(cd "$(dirname "$0")/.." && pwd)
cd "$kwm"
want=$(sed -n 's/.*minimum_zig_version = "\([0-9.]*\)".*/\1/p' build.zig.zon)
if [ -n "$want" ] && [ "$(zig version 2>/dev/null || true)" != "$want" ] && [ -s .zig-cache/playground/env.sh ]; then
  # shellcheck disable=SC1091
  source .zig-cache/playground/env.sh > /dev/null 2>&1 || true
  unset ZIG_GLOBAL_CACHE_DIR
fi

zig test src/lib/root.zig
if [ "${1:-}" != "lib" ]; then
  zig test --dep lib -Mroot=src/playground/root.zig -Mlib=src/lib/root.zig
fi
