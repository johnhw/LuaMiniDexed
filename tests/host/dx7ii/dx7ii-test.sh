#!/bin/bash
#
# Host test of the DX7II and TX802 voice features in Synth_Dexed's Dx7Note (see
# dx7ii-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/dx7ii/dx7ii-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/dx7ii-test" \
	"$HERE/dx7ii-test.cpp" "$DEXED/src/dx7note.cpp" "$DEXED/src/env.cpp" "$DEXED/src/pitchenv.cpp" \
	"$DEXED/src/porta.cpp" "$DEXED/src/freqlut.cpp" "$DEXED/src/exp2.cpp" "$DEXED/src/sin.cpp" \
	"$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/fm_core.cpp" "$DEXED/src/EngineMsfa.cpp"
"$OUT/dx7ii-test"
