#!/bin/bash
#
# Host test of the menus: the real Lua (menus, performances, synths, MIDI, scripts) with four synth cores
# over stand-in natives (world.lua), and a folder for the card.
#   menus-test.lua   what was once wrong, each as it showed
#   alone.lua        a kernel with one core alone starts, and what it says of itself is what the engine has
#   undo-fuzz.lua    changes at random through the menus (synths, voices, unison, every TG, loads, effects), each
#                    undone to the state before it, and all made again
#
# Usage: tests/host/menus/menus-test.sh [FIRST LAST [ROUNDS]]
#   FIRST LAST   the fuzz alone, with these seeds (default: the test, then seeds 1 to 6), ROUNDS each (20)
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"

need_cores dexed pad sid sampler square
g++ -std=c++17 -w -I"$OUT" -I"$SRC" -I"$SRC/core" -o "$OUT/api" "$HERE/api.cpp"
"$OUT/api" > "$OUT/api.lua"

status=0
if [ $# -lt 2 ]; then
	"$REPO/tests/limit.sh" 120 "$LUAJIT" "$HERE/menus-test.lua" "$REPO" "$OUT" || status=1
	"$REPO/tests/limit.sh" 120 "$LUAJIT" "$HERE/menus-test.lua" "$REPO" "$OUT" 1 || status=1		# (a Pi with one TG)
fi
for core in dexed pad sid sampler square; do		# (a kernel with that one alone)
	"$REPO/tests/limit.sh" 120 "$LUAJIT" "$HERE/alone.lua" "$REPO" "$OUT" $core || status=1
done
PIDS=()
for seed in $(seq "${1:-1}" "${2:-6}"); do
	"$REPO/tests/limit.sh" 300 "$LUAJIT" "$HERE/undo-fuzz.lua" "$REPO" "$OUT" "$seed" "${3:-20}" & PIDS+=($!)
done
for p in "${PIDS[@]}"; do wait "$p" || status=1; done
exit $status
