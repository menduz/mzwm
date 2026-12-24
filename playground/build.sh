#!/usr/bin/env bash
# Build only the playground: the wasm of the Zig of kwm into
# playground/kwm-wasm.js, then reload index.html in the browser. Nothing of
# kwm itself is built. The first run makes the environment (the compiler
# and pkg-config for the build graph of build.zig, and the Zig packages of
# build.zig.zon) in .zig-cache/playground/; the next runs take a second.
#
#   playground/build.sh              # a debug wasm (the default)
#   playground/build.sh -Dplayground-optimize=small
#
# `playground/test.sh` runs the tests of the playground and of src/lib/
# without this environment.
set -euo pipefail

kwm=$(cd "$(dirname "$0")/.." && pwd)
cache=$kwm/.zig-cache/playground
mkdir -p "$cache"
cd "$kwm"

# The environment of the package of kwm: the pinned Zig, pkg-config and
# wayland-scanner (build.zig asks for them before any step). Made again
# when the Nix files of the package change (a minute: Nix copies the tree
# and fetches the Zig packages again).
env_file=$cache/env.sh
if [ ! -s "$env_file" ] || [ -n "$(find flake.nix flake.lock nix/default.nix nix/zig.nix nix/zig-system-deps.nix -newer "$env_file" -print -quit)" ]; then
  echo "playground/build.sh: the environment of kwm (nix print-dev-env)" >&2
  nix print-dev-env "path:$kwm#kwm" > "$env_file.tmp"
  mv "$env_file.tmp" "$env_file"
fi

# The Zig packages for `zig build --system`, with a GC root here: a path
# without a root goes with the next garbage collection, and then `zig
# build` dies with a bare "reached unreachable code".
# (The link points into the store, whose times are 1970: a stamp file
# tells when the packages were made.)
deps=$cache/deps
if [ ! -e "$deps" ] || [ ! -e "$deps.stamp" ] || [ build.zig.zon -nt "$deps.stamp" ]; then
  echo "playground/build.sh: the Zig packages of kwm (nix build .#kwm.deps)" >&2
  nix build --out-link "$deps" "path:$kwm#kwm.deps"
  touch "$deps.stamp"
fi

# shellcheck disable=SC1090
source "$env_file" > /dev/null 2>&1 || true
unset ZIG_GLOBAL_CACHE_DIR
exec zig build playground --system "$deps" -Dkwim=true -Dtray=true -Doverlay=true "$@"
