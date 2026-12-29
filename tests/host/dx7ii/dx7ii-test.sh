#!/bin/bash
#
# Host test of the DX7II and TX802 voice features in Synth_Dexed's Dx7Note (see
# dx7ii-test.cpp). Needs g++.
#
# Usage: tests/host/dx7ii/dx7ii-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -std=c++11 -I"$DEXED" -I"$SRC/audio" -o "$OUT/dx7ii-test" \
	"$HERE/dx7ii-test.cpp" "$DEXED/dx7note.cpp" "$DEXED/env.cpp" "$DEXED/pitchenv.cpp" \
	"$DEXED/porta.cpp" "$DEXED/freqlut.cpp" "$DEXED/exp2.cpp" "$DEXED/sin.cpp" \
	"$DEXED/fm_op_kernel.cpp" "$DEXED/fm_core.cpp" "$DEXED/EngineMsfa.cpp"
"$OUT/dx7ii-test"
