#!/bin/sh
# The tests of labels.zig on the code of PROOF_ROOT_KWM: the examples of
# Model.v (Claims.v) and the random test of KH6. The Zig of kwm (0.17):
# the one on PATH, else the environment of playground/build.sh.
set -eu
repo=$(cd "$(dirname "$0")/../.." && pwd)
want=$(sed -n 's/.*minimum_zig_version = "\([0-9.]*\)".*/\1/p' "$repo/build.zig.zon")
if [ "$(zig version 2>/dev/null || true)" != "$want" ] && [ -s "$repo/.zig-cache/playground/env.sh" ]; then
  # shellcheck disable=SC1091
  . "$repo/.zig-cache/playground/env.sh" > /dev/null 2>&1 || true
  unset ZIG_GLOBAL_CACHE_DIR
fi
export ZIG_LOCAL_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/zig/local/kwm-proof-hints"
exec zig test "$PROOF_ROOT_KWM/src/lib/hints/labels.zig"
