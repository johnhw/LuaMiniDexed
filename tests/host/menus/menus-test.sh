#!/bin/bash
#
# Host test of the menus: the real Lua (menus, performances, synths, MIDI, scripts) with four synth cores
# over stand-in natives (world.lua), and a folder for the card.
#   undo-fuzz.lua    changes at random through the menus (synths, voices, unison, every TG, loads, effects), each
#                    undone to the state before it, and all made again
#
# Usage: tests/host/menus/menus-test.sh [FIRST LAST [ROUNDS]]
#   FIRST LAST   these seeds (default: 1 to 6), ROUNDS each (20)
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"

need_cores dexed pad sid sampler
g++ -std=c++17 -w -I"$OUT" -I"$SRC" -I"$SRC/core" -o "$OUT/api" "$HERE/api.cpp"
"$OUT/api" > "$OUT/api.lua"

status=0
PIDS=()
for seed in $(seq "${1:-1}" "${2:-6}"); do
	timeout 300 "$LUAJIT" "$HERE/undo-fuzz.lua" "$REPO" "$OUT" "$seed" "${3:-20}" & PIDS+=($!)
done
for p in "${PIDS[@]}"; do wait "$p" || status=1; done
exit $status
