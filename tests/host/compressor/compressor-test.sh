#!/bin/bash
#
# Host tests of the master compressor (src/audio/effect_compressor.cpp):
# its levels, timing, linked channels, DC blocker and cost; and that it compresses as each TG's compressor does
# with the same settings. Needs g++.
#
# Usage: tests/host/compressor/compressor-test.sh
#
. "$(dirname "$0")/../lib.sh"

FLAGS=(-DWITH_DEXED -D__circle__ -DRASPPI=4 -I"$SRC/audio/dsp/compat" -I"$DEXED")

# (the render tool's host headers stand in for Circle's)
g++ -O2 -std=c++14 -Wall -Wno-unused-function -I"$REPO/tools/render/hostinc" -I"$SRC/audio" -I"$SRC/support" "${FLAGS[@]}" \
	-o "$OUT/compressor-test" "$HERE/compressor-test.cpp" "$SRC/audio/effect_compressor.cpp"
"$OUT/compressor-test"
