#!/bin/bash
#
# Host test of the TX81Z's waves in Synth_Dexed's operator kernel (its C
# code; see waves-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/waves/waves-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_dexed

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/waves-test" \
	"$HERE/waves-test.cpp" "$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/sin.cpp"
"$OUT/waves-test"
