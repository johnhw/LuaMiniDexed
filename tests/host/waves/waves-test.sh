#!/bin/bash
#
# Host test of the TX81Z's waves in Synth_Dexed's operator kernel (its C
# code; see waves-test.cpp). Needs g++.
#
# Usage: tests/host/waves/waves-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -Wall -std=c++11 -I"$DEXED" -o "$OUT/waves-test" \
	"$HERE/waves-test.cpp" "$DEXED/fm_op_kernel.cpp" "$DEXED/sin.cpp"
"$OUT/waves-test"
