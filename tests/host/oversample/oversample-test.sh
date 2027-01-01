#!/bin/bash
#
# Host tests of the oversampled TGs (engine.oversampling; Synth_Dexed as
# src/cores/dexed/synth_dexed, oversample leaves it): the way down
# (src/audio/halfband.h) passes 0-20 kHz and lets nothing fold onto it; a TG at 2 to
# 32 times the rate has 1x's pitch, level and envelopes; its aliasing is
# gone, and its feedback keeps 1x's harmonics; and any voice, engine, wave,
# algorithm and change plays, and falls silent; and every other synth core's (cores-over-test.cpp). Needs g++ and the Synth_Dexed
# submodule checked out.
#
# Usage: tests/host/oversample/oversample-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ "${HostFlags[@]}" -fsanitize=address,bounds -fno-sanitize-recover=bounds -o "$OUT/oversample-test" \
	"$HERE/oversample-test.cpp" "${Dexed[@]}"
"$OUT/oversample-test"

# Every other core (cores-over-test.cpp): the same way down, in audio/tgnotes.h
need_upstream sampler
need_upstream sid
need_cores square pad sampler sid retro analog epiano piano grain drums
python3 "$SRC/cores/sampler/builtin.py" "$OUT/builtin.sf2"
SHIM=$REPO/patch_editor/wasm/shim
FLAGS=(-O2 -std=c++17 -w -D__circle__ -DVERSION='"1"' -fsanitize=address,undefined -fno-sanitize-recover=address -fno-sanitize=alignment,shift,signed-integer-overflow
	-I"$REPO/tests/host/sampler/inc" -I"$SHIM" -include "$SHIM/config_wasm.h" -I"$DEXED" -I"$SRC/audio/dsp/compat"
	-I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$OUT" -I"$SRC" -DBUILTIN_FONT="\"$OUT/builtin.sf2\"")
SID=$SRC/cores/sid/upstream/src
printf '%s\n' "$HERE/cores-over-test.cpp" "${Engine[@]}" "$SRC"/cores/{square,pad,sampler,sid,analog,epiano,piano,grain,drums}/tonegenerator.cpp "$SRC/cores/grain/clip.cpp" "$SRC/cores/epiano/engine/epiano.c" "$SRC/cores/pad/wave.cpp" "$SRC"/cores/retro/{tonegenerator,chiposc}.cpp \
	"$SRC"/cores/sampler/{font.cpp,builtin.S} "$SRC"/support/arena.cpp \
	"$SID"/{sid,voice,wave,envelope,filter,extfilt,pot,wave6581_*,wave8580_*}.cc |
	xargs -P 8 -I{} sh -c 'f=$1; o=$2/over-$(echo "$f" | cksum | cut -d" " -f1).o; shift 2; exec "$@" -c -o "$o" "$f"' sh {} "$OUT" g++ "${FLAGS[@]}"
g++ -fsanitize=address,undefined -o "$OUT/cores-over-test" "$OUT"/over-*.o
ASAN_OPTIONS=detect_leaks=0 "$OUT/cores-over-test"
