#!/bin/bash
#
# The effects as the engine has them (src/core/effects.cpp, synthengine.cpp): an effect turned on or
# off, the reverb's type, a panic, a TG far too loud. Needs g++, Synth_Dexed.
#
# Usage: tests/host/effects/effects-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed
need_cores dexed

SHIM=$REPO/patch_editor/wasm/shim
FLAGS=(-O1 -g -std=c++17 -w -D__circle__ -fsanitize=address,undefined -fno-sanitize-recover=address -fno-sanitize=alignment,shift,signed-integer-overflow
	-I"$SHIM" -include "$SHIM/config_wasm.h" -I"$DEXED/src" -I"$SRC/audio/dsp/compat"
	-I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$OUT" -I"$SRC")
PIDS=()
N=0
for f in "$HERE/effects-test.cpp" "$SRC"/core/{synthengine,effects}.cpp "$SRC/cores/dexed/tonegenerator.cpp" "$DEXED"/src/*.cpp \
	 "$SRC"/audio/{curves,effect_platervbstereo,effect_dattorro,effect_delay,effect_chorus,effect_eq,effect_stereo,effect_compressor}.cpp; do
	N=$((N + 1))
	g++ "${FLAGS[@]}" -fno-access-control -c -o "$OUT/$N.o" "$f" & PIDS+=($!)
done
for p in "${PIDS[@]}"; do wait "$p" || { wait; exit 1; }; done
g++ -fsanitize=address,undefined -o "$OUT/effects-test" "$OUT"/*.o
export ASAN_OPTIONS=detect_leaks=0		# (the engines are for ever)
# The default route is in fx.lua too
"$OUT/effects-test" route > "$OUT/route"
sed -n '/^M.DefaultRoute/,/^}/s/.*effect = "\(.*\)", from = "\(.*\)", to = "\(.*\)".*/\1 \2 \3/p' "$SRC/lua/fx.lua" | diff "$OUT/route" - ||
	{ echo "FAILED: the default route of effects.cpp and fx.lua"; exit 1; }
"$OUT/effects-test"
