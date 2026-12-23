#!/bin/bash
#
# Host test of the TX81Z's waves in Synth_Dexed's log-domain engines, mki and
# opl (see logwaves-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/logwaves/logwaves-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/logwaves-test" \
	"$HERE/logwaves-test.cpp" "$DEXED/src/EngineMkI.cpp" "$DEXED/src/EngineOpl.cpp" \
	"$DEXED/src/fm_core.cpp" "$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/sin.cpp" "$DEXED/src/exp2.cpp"
"$OUT/logwaves-test"
