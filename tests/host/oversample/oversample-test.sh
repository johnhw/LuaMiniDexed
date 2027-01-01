#!/bin/bash
#
# Host tests of the oversampled TGs (engine.oversampling; Synth_Dexed as
# src/cores/dexed/synth_dexed, oversample leaves it): the way down
# (src/audio/halfband.h) passes 0-20 kHz and lets nothing fold onto it; a TG at 2 to
# 32 times the rate has 1x's pitch, level and envelopes; its aliasing is
# gone, and its feedback keeps 1x's harmonics; and any voice, engine, wave,
# algorithm and change plays, and falls silent; and every other synth core's (cores-over-test.cpp),
# with a voice whose notes hold: tests/host/NAME/steady.txt, where the plain one is not that. Needs g++ and the Synth_Dexed
# submodule checked out.
#
# Usage: tests/host/oversample/oversample-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ "${HostFlags[@]}" -fsanitize=address,bounds -fno-sanitize-recover=bounds -o "$OUT/oversample-test" \
	"$HERE/oversample-test.cpp" "${Dexed[@]}"
"$OUT/oversample-test"

# Every other core (cores-over-test.cpp): the same way down, in audio/tgnotes.h
Others=${Cores/dexed /}
for c in $Others; do [ ! -e "$SRC/cores/$c/upstream" ] || need_upstream "$c"; done
# shellcheck disable=SC2086
need_cores $Others
# shellcheck disable=SC2086
core_sources $Others > "$OUT/sources"
python3 "$SRC/cores/sampler/builtin.py" "$OUT/builtin.sf2"
SHIM=$REPO/patch_editor/wasm/shim
FLAGS=(-O2 -std=c++17 -w -D__circle__ -DVERSION='"1"' -fsanitize=address,undefined -fno-sanitize-recover=address -fno-sanitize=alignment,shift,signed-integer-overflow
	-I"$REPO/tests/host/sampler/inc" -I"$SHIM" -include "$SHIM/config_wasm.h" -I"$DEXED" -I"$SRC/audio/dsp/compat"
	-I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$OUT" -I"$SRC" -DBUILTIN_FONT="\"$OUT/builtin.sf2\"")
printf '%s\n' "$HERE/cores-over-test.cpp" "${Engine[@]}" "$SRC"/support/arena.cpp $(cat "$OUT/sources") |
	xargs -P 8 -I{} sh -c 'f=$1; o=$2/over-$(echo "$f" | cksum | cut -d" " -f1).o; shift 2; exec "$@" -c -o "$o" "$f"' sh {} "$OUT" g++ "${FLAGS[@]}"
g++ -fsanitize=address,undefined -o "$OUT/cores-over-test" "$OUT"/over-*.o
ASAN_OPTIONS=detect_leaks=0 "$OUT/cores-over-test" "$REPO/tests/host"
