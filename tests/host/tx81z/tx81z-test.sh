#!/bin/bash
#
# Host test of the TX81Z's operator features in Synth_Dexed's Dx7Note (see
# tx81z-test.cpp). Needs g++.
#
# Usage: tests/host/tx81z/tx81z-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -std=c++11 -I"$DEXED" -I"$SRC/audio" -o "$OUT/tx81z-test" \
	"$HERE/tx81z-test.cpp" "$DEXED/dx7note.cpp" "$DEXED/env.cpp" "$DEXED/pitchenv.cpp" \
	"$DEXED/porta.cpp" "$DEXED/freqlut.cpp" "$DEXED/exp2.cpp" "$DEXED/sin.cpp" \
	"$DEXED/fm_op_kernel.cpp" "$DEXED/fm_core.cpp" "$DEXED/EngineMsfa.cpp"
"$OUT/tx81z-test"
