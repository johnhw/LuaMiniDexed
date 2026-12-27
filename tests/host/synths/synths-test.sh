#!/bin/bash
#
# Several synth cores in one engine (CSynthEngine::SetCore), on this computer with the sanitisers:
# a TG's synth changed at random while every TG plays; that nothing sounds of the one before after its
# last chunk, that the new one has the TG's settings, and that a TG that nobody
# touches sounds to the bit as it does alone. Needs g++, Synth_Dexed.
#
# Usage: tests/host/synths/synths-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed
need_cores dexed square pad sampler
TSF=$REPO/src/cores/sampler/upstream
[ -f "$TSF/tsf.h" ] || skip "the submodule TinySoundFont is not checked out"
DIFFS=$(sed -n 's/.*foreach p,\([^,]*\),.*tsf-.*/\1/p' "$SRC/cores/sampler/core.mk")		# (the build's)
# shellcheck disable=SC2046
[ -n "$DIFFS" ] && [ "$(sh "$SRC/cores/apply-patches.sh" -w "$TSF" $(printf "$SRC/cores/sampler/patches/tsf-%s.diff " $DIFFS))" = yes ] ||
	{ echo "FAILED: cores/sampler/patches/tsf-*.diff do not apply"; exit 1; }
python3 "$SRC/cores/sampler/builtin.py" "$OUT/builtin.sf2"

SHIM=$REPO/patch_editor/wasm/shim
FLAGS=(-O1 -g -std=c++17 -w -D__circle__ -fsanitize=address,undefined -fno-sanitize-recover=address -fno-sanitize=alignment,shift,signed-integer-overflow
	-I"$REPO/tests/host/sampler/inc" -I"$SHIM" -include "$SHIM/config_wasm.h" -I"$DEXED/src" -I"$SRC/audio/dsp/compat"
	-I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$TSF" -I"$OUT" -I"$SRC" -DBUILTIN_FONT="\"$OUT/builtin.sf2\"")
PIDS=()
N=0
for f in "$HERE/synths-test.cpp" "$SRC"/core/{synthengine,effects}.cpp "$SRC"/cores/{dexed,square,pad,sampler}/tonegenerator.cpp "$SRC/cores/pad/wave.cpp" \
	 "$SRC"/cores/sampler/{font.cpp,builtin.S} \
	 "$SRC/support/arena.cpp" "$DEXED"/src/*.cpp \
	 "$SRC"/audio/{curves,effect_platervbstereo,effect_dattorro,effect_delay,effect_chorus,effect_eq,effect_stereo,effect_compressor}.cpp; do
	N=$((N + 1))
	g++ "${FLAGS[@]}" -fno-access-control -c -o "$OUT/$N.o" "$f" & PIDS+=($!)
done
for p in "${PIDS[@]}"; do wait "$p" || { wait; exit 1; }; done
g++ -fsanitize=address,undefined -o "$OUT/synths-test" "$OUT"/*.o
ASAN_OPTIONS=detect_leaks=0 "$OUT/synths-test"		# (the engines are for ever)
