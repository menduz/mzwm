#!/usr/bin/env bash
# Write playground/assets.js: the Terminus fonts of nixpkgs and the GTK themes
# in the folders where kwm looks for them (refer to theme.zig).
#
# Usage: gen-assets.sh [TERMINUS_FONT_DIR]
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)

fonts=${1:-}
if [ -z "$fonts" ]; then
  out=$(nix build --no-link --print-out-paths --inputs-from "$here/.." nixpkgs#terminus_font)
  fonts=$out/share/fonts/terminus
fi
if [ ! -d "$fonts" ]; then
  echo "gen-assets.sh: $fonts is not a directory" >&2
  exit 1
fi

args=(--fonts "$fonts")
args+=(--themes "${XDG_DATA_HOME:-$HOME/.local/share}/themes" --themes "$HOME/.themes")
IFS=: read -ra dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
for dir in "${dirs[@]}"; do
  [ -n "$dir" ] && args+=(--themes "$dir/themes")
done

exec python3 -I "$here/gen-assets.py" "${args[@]}"
