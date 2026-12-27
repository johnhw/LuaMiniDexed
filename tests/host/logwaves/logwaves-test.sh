#!/bin/bash
#
# Host test of the TX81Z's waves in Synth_Dexed's log-domain engines, mki and
# opl (see logwaves-test.cpp). Needs g++.
#
# Usage: tests/host/logwaves/logwaves-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -std=c++11 -I"$DEXED" -o "$OUT/logwaves-test" \
	"$HERE/logwaves-test.cpp" "$DEXED/EngineMkI.cpp" "$DEXED/EngineOpl.cpp" \
	"$DEXED/fm_core.cpp" "$DEXED/fm_op_kernel.cpp" "$DEXED/sin.cpp" "$DEXED/exp2.cpp"
"$OUT/logwaves-test"
