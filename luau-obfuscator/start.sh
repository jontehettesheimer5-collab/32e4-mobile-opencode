#!/usr/bin/env bash
# Drag-and-drop launcher (macOS / Linux).
#
#   ./start.sh                 -> opens a prompt; drag a file into the
#                                 terminal window and press Enter
#   ./start.sh file1 file2 ... -> obfuscates each file directly
#
# For each input it writes <name>.obf.lua and a PRIVATE <name>.map.json
# next to the original. Set PRESET / SEED env vars to override.

set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRESET="${PRESET:-balanced}"
SEED="${SEED:-default}"   # reproducible by default; export SEED=... to change

# Find a Lua interpreter.
LUA=""
for cand in lua lua5.4 lua5.3 lua5.2 lua5.1 luajit; do
  if command -v "$cand" >/dev/null 2>&1; then LUA="$cand"; break; fi
done
if [ -z "$LUA" ]; then
  echo "No Lua interpreter found. Install one:"
  echo "  macOS:  brew install lua"
  echo "  Debian: sudo apt-get install lua5.4"
  exit 1
fi

obfuscate_one() {
  local in="$1"
  # Strip surrounding quotes a drag may add.
  in="${in%\"}"; in="${in#\"}"; in="${in%\'}"; in="${in#\'}"
  [ -z "$in" ] && return 1
  if [ ! -f "$in" ]; then echo "  ! not found: $in"; return 1; fi
  local dir base out map
  dir="$(dirname "$in")"
  base="$(basename "$in")"
  base="${base%.*}"
  out="$dir/$base.obf.lua"
  map="$dir/$base.map.json"
  echo "  -> $out   (preset=$PRESET seed=$SEED)"
  if "$LUA" "$DIR/bin/obfuscate" --preset "$PRESET" --seed "$SEED" \
       --map "$map" --stats "$in" -o "$out"; then
    echo "     done."
  else
    echo "     FAILED (see message above)."
  fi
}

if [ "$#" -gt 0 ]; then
  for f in "$@"; do obfuscate_one "$f"; done
  exit 0
fi

echo "=============================================="
echo "  Luau Obfuscator  (preset=$PRESET)"
echo "  Drag a .lua/.txt file here and press Enter."
echo "  Press Enter on an empty line to quit."
echo "=============================================="
while true; do
  printf "file> "
  IFS= read -r line || break
  [ -z "$line" ] && break
  obfuscate_one "$line"
done
