#!/bin/bash
#
# Host test of the TX81Z's operator features in Synth_Dexed's Dx7Note (see
# tx81z-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/tx81z/tx81z-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/tx81z-test" \
	"$HERE/tx81z-test.cpp" "$DEXED/src/dx7note.cpp" "$DEXED/src/env.cpp" "$DEXED/src/pitchenv.cpp" \
	"$DEXED/src/porta.cpp" "$DEXED/src/freqlut.cpp" "$DEXED/src/exp2.cpp" "$DEXED/src/sin.cpp" \
	"$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/fm_core.cpp" "$DEXED/src/EngineMsfa.cpp"
"$OUT/tx81z-test"
