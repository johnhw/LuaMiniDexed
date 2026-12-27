#!/bin/bash
#
# Host tests of the oversampled TGs (engine.oversampling; Synth_Dexed as
# src/cores/dexed/patches/synth-dexed-oversample.diff leaves it): the way down
# (PluginFxDown) passes 0-20 kHz and lets nothing fold onto it; a TG at 2 to
# 32 times the rate has 1x's pitch, level and envelopes; its aliasing is
# gone, and its feedback keeps 1x's harmonics; and any voice, engine, wave,
# algorithm and change plays, and falls silent. Needs g++ and the Synth_Dexed
# submodule checked out.
#
# Usage: tests/host/oversample/oversample-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ "${HostFlags[@]}" -fsanitize=address,bounds -fno-sanitize-recover=bounds -o "$OUT/oversample-test" \
	"$HERE/oversample-test.cpp" "$DEXED"/src/*.cpp
"$OUT/oversample-test"
