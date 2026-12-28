#!/bin/bash
#
# The menus as a graph of states and actions, walked in the real Lua on this computer, and what the
# graph says of them: whether one can get everywhere and back, how far it is, what a mistake costs,
# whether a control does the same everywhere, what cannot be taken back; and the dodgy places,
# worst first. What each means, and what it leaves out: notes/ui-graph.md.
#
# Usage: tools/uigraph/uigraph.sh [-t TGS] [-c FILE.lua] [-a]
#   -t TGS    the Pi's tone generators (8; 1 to 32)
#   -c FILE   a Lua file run before the menus are built, as SD:/lua/startup.lua is: to try a change
#             of the menus (menu/layout.lua's tables) or of the controls (config.current.controls)
#   -a        all of each list, not its first lines
#
# Needs g++ and a host LuaJIT (tests/host/luajit.sh finds it). 8 TGs take about half a minute.
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
SRC=$REPO/src
. "$REPO/tests/host/luajit.sh"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
mkdir "$OUT/cores"
sh "$SRC/cores/cores.sh" "$SRC/cores" dexed > "$OUT/cores/cores.h"
g++ -std=c++17 -w -I"$OUT" -I"$SRC" -I"$SRC/core" -o "$OUT/api" "$REPO/tests/host/menus/api.cpp"
"$OUT/api" > "$OUT/api.lua"
"$LUAJIT" "$HERE/uigraph.lua" "$REPO" "$OUT" "$@"
