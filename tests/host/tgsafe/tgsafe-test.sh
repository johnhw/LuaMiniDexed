#!/bin/bash
#
# Host test of what keeps a TG's sound safe (tgsafe-test.cpp): the whole
# engine (src/core/synthengine.cpp, its effects and Synth_Dexed, with the
# browser build's stand-in for Circle). The classic filter at low
# sample rates; a TG whose filter, drive or compressor has a NaN in it: that
# TG alone starts from silence, the others play on; a key curve above note
# 127; the controllers set while a TG renders; an operator's extension on a held
# note; the compressor on a long chunk. Needs g++ and the Synth_Dexed submodule.
#
# Usage: tests/host/tgsafe/tgsafe-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed
need_cores dexed

SHIM=$REPO/patch_editor/wasm/shim
# (tgqueue/inc: a spin lock that locks)
FLAGS=(-O1 -std=c++17 -w -D__circle__ -I"$REPO/tests/host/tgqueue/inc" -I"$SHIM" -include "$SHIM/config_wasm.h" -I"$DEXED/src" -I"$SRC/audio/dsp/compat"
	-I"$SRC/cores/dexed" -I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$OUT" -I"$SRC")
PIDS=()
# (-fno-access-control: the test puts a NaN in the filters' private state)
for f in "$HERE/tgsafe-test.cpp" "$SRC"/core/{synthengine,effects}.cpp "$SRC/cores/dexed/tonegenerator.cpp" "$DEXED"/src/*.cpp \
	 "$SRC"/audio/{curves,effect_platervbstereo,effect_dattorro,effect_delay,effect_chorus,effect_eq,effect_stereo,effect_compressor}.cpp; do
	g++ "${FLAGS[@]}" -fno-access-control -c -o "$OUT/$(basename "$f" .cpp).o" "$f" & PIDS+=($!)
done
for p in "${PIDS[@]}"; do wait "$p" || { wait; exit 1; }; done
g++ -pthread -o "$OUT/tgsafe-test" "$OUT"/*.o
"$OUT/tgsafe-test"
